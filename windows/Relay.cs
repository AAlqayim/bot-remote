using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace BotRemoteHelper;

public record RelayBot(string id, bool? on, int battery, int rssi);
public record RelayMsg(string t, string id, double ts, string? bot = null, string? frame = null,
                       bool? ok = null, string? err = null, string? data = null, List<RelayBot>? bots = null);

/// Pairing code -> relay topic + AES-256-GCM key. The code never leaves the two devices.
public sealed class Channel
{
    const string Alphabet = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
    static readonly JsonSerializerOptions J = new() { DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull };
    readonly byte[] key;
    public string Code { get; }
    public string Topic { get; }

    public Channel(string code)
    {
        Code = new string(code.ToUpperInvariant().Where(c => Alphabet.Contains(c)).ToArray());
        key = SHA256.HashData(Encoding.UTF8.GetBytes("botremote-key-" + Code));
        Topic = "br" + Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes("botremote-topic-" + Code))).ToLowerInvariant()[..28];
    }

    /// 16 characters, 80 random bits.
    public static string NewCode() => new(RandomNumberGenerator.GetBytes(16).Select(b => Alphabet[b & 31]).ToArray());
    public string Pretty => string.Join("-", Enumerable.Range(0, 4).Select(i => Code.Substring(i * 4, 4)));

    public string Seal(RelayMsg m)
    {
        var plain = JsonSerializer.SerializeToUtf8Bytes(m, J);
        var o = new byte[12 + plain.Length + 16];
        RandomNumberGenerator.Fill(o.AsSpan(0, 12));
        using var g = new AesGcm(key, 16);
        g.Encrypt(o.AsSpan(0, 12), plain, o.AsSpan(12, plain.Length), o.AsSpan(12 + plain.Length, 16));
        return Convert.ToBase64String(o);
    }

    public RelayMsg? Open(string s)
    {
        try
        {
            var b = Convert.FromBase64String(s);
            var plain = new byte[b.Length - 28];
            using var g = new AesGcm(key, 16);
            g.Decrypt(b.AsSpan(0, 12), b.AsSpan(12, plain.Length), b.AsSpan(b.Length - 16, 16), plain);
            return JsonSerializer.Deserialize<RelayMsg>(plain);
        }
        catch { return null; }
    }
}

public interface IBots
{
    List<RelayBot> Snapshot();
    Task<byte[]> Send(string bot, byte[] frame, CancellationToken ct);
}

/// Listens for commands and answers them. Publishes only when asked (the free relay allows 250 messages a day).
public sealed class Relay(Channel ch, IBots bots, Action<bool> online, Action<string, bool> log)
{
    static readonly HttpClient Http = new() { Timeout = Timeout.InfiniteTimeSpan };
    readonly HashSet<string> seen = new();
    static double Now => DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0;

    public async Task Run(CancellationToken ct)
    {
        var wait = 1;
        while (!ct.IsCancellationRequested)
        {
            try
            {
                using var r = await Http.GetAsync($"https://ntfy.sh/{ch.Topic}c/json", HttpCompletionOption.ResponseHeadersRead, ct);
                r.EnsureSuccessStatusCode();
                using var rd = new StreamReader(await r.Content.ReadAsStreamAsync(ct));
                while (true)
                {
                    // the relay sends regular keepalives; a long silence means the connection died
                    using var quiet = CancellationTokenSource.CreateLinkedTokenSource(ct);
                    quiet.CancelAfter(TimeSpan.FromSeconds(100));
                    var line = await rd.ReadLineAsync(quiet.Token);
                    if (line is null) break;
                    if (line.Length == 0) continue;
                    online(true); wait = 1;
                    using var d = JsonDocument.Parse(line);
                    if (d.RootElement.GetProperty("event").GetString() != "message") continue;
                    if (d.RootElement.TryGetProperty("message", out var m) && ch.Open(m.GetString() ?? "") is { } msg)
                        _ = Handle(msg, ct);
                }
            }
            catch { if (ct.IsCancellationRequested) return; }
            online(false);
            try { await Task.Delay(TimeSpan.FromSeconds(wait), ct); } catch { return; }
            wait = Math.Min(30, wait * 2);
        }
    }

    async Task Handle(RelayMsg m, CancellationToken ct)
    {
        lock (seen)
        {
            if (Math.Abs(Now - m.ts) > 120 || !seen.Add(m.id)) return;
            if (seen.Count > 2000) { seen.Clear(); seen.Add(m.id); }
        }
        RelayMsg reply;
        if (m.t == "ping") reply = new("res", m.id, Now, ok: true, bots: bots.Snapshot());
        else if (m.t == "req" && m.bot is not null && m.frame is not null)
        {
            try
            {
                var f = Convert.FromHexString(m.frame);
                if (f.Length is < 2 or > 20 || f[0] != 0x57) throw new Exception("Not a Bot command");
                using var limit = CancellationTokenSource.CreateLinkedTokenSource(ct);
                limit.CancelAfter(TimeSpan.FromSeconds(18));
                var data = await bots.Send(m.bot, f, limit.Token);
                log(Describe(f), data.Length > 0 && (data[0] == 1 || data[0] == 5));
                reply = new("res", m.id, Now, ok: true, data: Convert.ToHexString(data));
            }
            catch (Exception e)
            {
                var err = e is OperationCanceledException or TimeoutException ? "The Bot didn't answer the PC" : e.Message;
                log(err, false);
                reply = new("res", m.id, Now, ok: false, err: err);
            }
        }
        else return;
        for (var i = 0; i < 3 && !ct.IsCancellationRequested; i++)
        {
            try
            {
                using var c = new StringContent(ch.Seal(reply));
                using var r = await Http.PostAsync($"https://ntfy.sh/{ch.Topic}s", c, ct);
                if (r.IsSuccessStatusCode) return;
            }
            catch { }
            try { await Task.Delay(700, ct); } catch { return; }
        }
    }

    static string Describe(byte[] f)
    {
        var arg = f[^1];
        return (f[1] & 0x0F) switch
        {
            1 => arg switch { 0 => "Press", 1 => "Turn on", 2 => "Turn off", 3 => "Arm down", 4 => "Arm up", _ => "Action" },
            2 => "Read Bot info", 8 => "Read schedule", 9 => "Update schedule", _ => "Change setting"
        };
    }
}
