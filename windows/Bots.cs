using System.Collections.Concurrent;
using System.Runtime.InteropServices.WindowsRuntime;
using Windows.Devices.Bluetooth;
using Windows.Devices.Bluetooth.Advertisement;
using Windows.Devices.Bluetooth.GenericAttributeProfile;

namespace BotRemoteHelper;

/// Finds SwitchBot Bots over Bluetooth and exchanges raw commands with them.
public sealed class Bots : IBots
{
    static readonly Guid Service = new("cba20d00-224d-11e6-9fb8-0002a5d5c51b");
    static readonly Guid Tx = new("cba20002-224d-11e6-9fb8-0002a5d5c51b");
    static readonly Guid Rx = new("cba20003-224d-11e6-9fb8-0002a5d5c51b");

    record Seen(ulong Addr, BluetoothAddressType Type, bool? On, int Battery, int Rssi, DateTime At);
    readonly ConcurrentDictionary<string, Seen> seen = new();
    readonly BluetoothLEAdvertisementWatcher watcher = new() { ScanningMode = BluetoothLEScanningMode.Active };
    readonly SemaphoreSlim gate = new(1, 1);
    Link? link;
    CancellationTokenSource? idle;

    public Bots()
    {
        watcher.Received += (_, e) =>
        {
            foreach (var s in e.Advertisement.GetSectionsByType(0x16)) // service data, 16-bit UUID
            {
                var b = s.Data.ToArray();
                if (b.Length < 5) continue;
                var uuid = b[0] | b[1] << 8;
                if (uuid is not (0xFD3D or 0x0D00) || (b[2] & 0x7F) != 0x48) continue;
                var id = string.Join(":", BitConverter.GetBytes(e.BluetoothAddress).Take(6).Reverse().Select(x => x.ToString("X2")));
                bool? on = (b[3] & 0x80) != 0 ? (b[3] & 0x40) == 0 : null;
                seen[id] = new(e.BluetoothAddress, e.BluetoothAddressType, on, b[4] & 0x7F, e.RawSignalStrengthInDBm, DateTime.Now);
            }
        };
    }

    public static async Task<string?> Problem()
    {
        var a = await BluetoothAdapter.GetDefaultAsync();
        if (a is null) return "This PC has no Bluetooth. A USB Bluetooth dongle fixes that.";
        if (!a.IsLowEnergySupported) return "This PC's Bluetooth is too old for the Bot.";
        var radio = await a.GetRadioAsync();
        return radio?.State == Windows.Devices.Radios.RadioState.On ? null : "Bluetooth is turned off in Windows.";
    }

    /// Safe to call repeatedly: restarts scanning after sleep or a Bluetooth toggle.
    public void EnsureScanning()
    {
        if (watcher.Status == BluetoothLEAdvertisementWatcherStatus.Started) return;
        try { watcher.Start(); } catch { }
    }

    public List<RelayBot> Snapshot() => seen.Where(k => DateTime.Now - k.Value.At < TimeSpan.FromMinutes(10))
        .OrderByDescending(k => k.Value.Rssi).Select(k => new RelayBot(k.Key, k.Value.On, k.Value.Battery, k.Value.Rssi)).ToList();

    public async Task<byte[]> Send(string bot, byte[] frame, CancellationToken ct)
    {
        await gate.WaitAsync(ct);
        try
        {
            idle?.Cancel();
            for (var attempt = 0; ; attempt++)
            {
                var wrote = false;
                try
                {
                    if (link is null || link.Id != bot || !link.Alive)
                    {
                        link?.Dispose(); link = null;
                        if (!seen.TryGetValue(bot, out var s)) throw new Exception("The PC can't see the Bot over Bluetooth");
                        link = await Link.Open(bot, s.Addr, s.Type, ct);
                    }
                    return await link.Exchange(frame, () => wrote = true, ct);
                }
                catch (Exception) when (!ct.IsCancellationRequested && attempt < 2 && !wrote)
                {
                    // only retry when nothing was sent, so a press never happens twice
                    link?.Dispose(); link = null;
                    await Task.Delay(400, ct);
                }
            }
        }
        catch { link?.Dispose(); link = null; throw; }
        finally
        {
            var c = idle = new CancellationTokenSource();
            _ = CloseWhenIdle(c);
            gate.Release();
        }
    }

    async Task CloseWhenIdle(CancellationTokenSource c)
    {
        try { await Task.Delay(8000, c.Token); } catch { return; }
        await gate.WaitAsync();
        try { if (!c.IsCancellationRequested) { link?.Dispose(); link = null; } } finally { gate.Release(); }
    }

    sealed class Link : IDisposable
    {
        public string Id = "";
        BluetoothLEDevice? dev;
        GattDeviceService? svc;
        GattCharacteristic? tx, rx;
        TaskCompletionSource<byte[]>? waiting;
        public bool Alive => dev?.ConnectionStatus == BluetoothConnectionStatus.Connected;

        public static async Task<Link> Open(string id, ulong addr, BluetoothAddressType type, CancellationToken ct)
        {
            var l = new Link { Id = id };
            try
            {
                l.dev = await BluetoothLEDevice.FromBluetoothAddressAsync(addr, type).AsTask(ct) ?? throw new Exception("The Bot is out of the PC's range");
                var s = await l.dev.GetGattServicesForUuidAsync(Service, BluetoothCacheMode.Uncached).AsTask(ct);
                if (s.Status != GattCommunicationStatus.Success || s.Services.Count == 0) throw new Exception("The PC couldn't connect to the Bot");
                l.svc = s.Services[0];
                var c = await l.svc.GetCharacteristicsAsync(BluetoothCacheMode.Uncached).AsTask(ct);
                if (c.Status != GattCommunicationStatus.Success) throw new Exception("The PC couldn't connect to the Bot");
                l.tx = c.Characteristics.First(x => x.Uuid == Tx);
                l.rx = c.Characteristics.First(x => x.Uuid == Rx);
                l.rx.ValueChanged += l.OnValue;
                var n = await l.rx.WriteClientCharacteristicConfigurationDescriptorAsync(GattClientCharacteristicConfigurationDescriptorValue.Notify).AsTask(ct);
                if (n != GattCommunicationStatus.Success) throw new Exception("The PC couldn't connect to the Bot");
                return l;
            }
            catch { l.Dispose(); throw; }
        }

        void OnValue(GattCharacteristic c, GattValueChangedEventArgs e) => waiting?.TrySetResult(e.CharacteristicValue.ToArray());

        public async Task<byte[]> Exchange(byte[] frame, Action wrote, CancellationToken ct)
        {
            var w = waiting = new(TaskCreationOptions.RunContinuationsAsynchronously);
            wrote();
            var opt = tx!.CharacteristicProperties.HasFlag(GattCharacteristicProperties.WriteWithoutResponse) ? GattWriteOption.WriteWithoutResponse : GattWriteOption.WriteWithResponse;
            var r = await tx.WriteValueAsync(frame.AsBuffer(), opt).AsTask(ct);
            if (r != GattCommunicationStatus.Success) throw new Exception("The Bot disconnected");
            return await w.Task.WaitAsync(TimeSpan.FromSeconds(6), ct);
        }

        public void Dispose()
        {
            if (rx is not null) rx.ValueChanged -= OnValue;
            svc?.Dispose(); dev?.Dispose();
        }
    }
}

/// Pretend Bot for the automated relay test.
public sealed class FakeBots : IBots
{
    bool on;
    public List<RelayBot> Snapshot() => [new("AA:BB:CC:DD:EE:FF", on, 87, -55)];
    public Task<byte[]> Send(string bot, byte[] f, CancellationToken ct)
    {
        if (f[1] == 1) on = f[^1] == 1;
        return Task.FromResult(new byte[] { 1 });
    }
}
