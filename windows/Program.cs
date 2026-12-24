using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32;

namespace BotRemoteHelper;

static class Program
{
    [STAThread]
    static void Main(string[] args)
    {
        if (args.Length == 2 && args[0] == "--relay-test")
        {
            var stop = new CancellationTokenSource(TimeSpan.FromSeconds(90));
            new Relay(new Channel(args[1]), new FakeBots(), _ => { }, (_, _) => { }).Run(stop.Token).Wait();
            return;
        }
        using var one = new Mutex(true, "BotRemoteHelper", out var first);
        if (!first) { MessageBox.Show("Bot Remote Helper is already running. Look for it next to the clock."); return; }
        ApplicationConfiguration.Initialize();
        var w = new MainWindow(args.Contains("--tray"), args.Contains("--shot"));
        Application.Run(w);
    }
}

sealed class MainWindow : Form
{
    static readonly Color Bg = Color.FromArgb(18, 21, 27), Raised = Color.FromArgb(31, 35, 43), Mint = Color.FromArgb(61, 242, 166),
        Dim = Color.FromArgb(150, 156, 168), Warn = Color.FromArgb(255, 194, 77);
    static readonly string Dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "BotRemoteHelper");
    static readonly string CodeFile = Path.Combine(Dir, "pairing.dat"), SleepFile = Path.Combine(Dir, "allow-sleep");
    const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run", RunName = "BotRemoteHelper";

    readonly Bots bots = new();
    readonly NotifyIcon tray = new();
    readonly Label status, code, bot, activity;
    readonly CheckBox startup, awake;
    readonly bool shot;
    readonly List<string> recent = [];
    bool hideFirst, online, quitting;
    Channel ch;
    CancellationTokenSource stop = new();
    string? problem;

    [DllImport("kernel32.dll")] static extern uint SetThreadExecutionState(uint f);

    public MainWindow(bool startHidden, bool shot)
    {
        hideFirst = startHidden; this.shot = shot;
        ch = new Channel(LoadCode() ?? SaveCode(Channel.NewCode()));
        Text = "Bot Remote Helper";
        AutoScaleDimensions = new SizeF(96, 96);
        AutoScaleMode = AutoScaleMode.Dpi;
        ClientSize = new Size(460, 548);
        FormBorderStyle = FormBorderStyle.FixedSingle;
        MaximizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;
        BackColor = Bg; ForeColor = Color.White;
        Font = new Font("Segoe UI", 10f);
        try { Icon = Icon.ExtractAssociatedIcon(Environment.ProcessPath!)!; } catch { }

        Add("Bot Remote Helper", 24, 18, 412, 36, 17f, Color.White, true);
        status = Add("Connecting…", 24, 56, 412, 26, 10.5f, Warn);
        Add("Type this code in Bot Remote on your phone", 24, 98, 412, 24, 10f, Dim);
        code = Add(ch.Pretty, 24, 124, 412, 60, 19f, Mint, true);
        code.BackColor = Raised; code.TextAlign = ContentAlignment.MiddleCenter; code.Font = new Font("Consolas", 19f, FontStyle.Bold);
        Add("Settings → Control from anywhere. Keep the code private.", 24, 190, 412, 22, 9f, Dim);
        Add("Bots this PC can reach", 24, 228, 412, 24, 10f, Dim);
        bot = Add("Searching…", 24, 252, 412, 62, 10.5f, Color.White);
        Add("Recent", 24, 320, 412, 24, 10f, Dim);
        activity = Add("Nothing yet", 24, 344, 412, 88, 10f, Color.White);
        startup = Check("Start with Windows", 438);
        awake = Check("Keep this PC awake (the screen can still turn off)", 466);
        startup.Checked = IsStartup(); awake.Checked = !File.Exists(SleepFile);
        startup.CheckedChanged += (_, _) => SetStartup(startup.Checked);
        awake.CheckedChanged += (_, _) =>
        {
            if (awake.Checked) File.Delete(SleepFile); else File.WriteAllText(SleepFile, "");
            ApplyAwake();
        };
        var fresh = new LinkLabel { Text = "Make a new code", LinkColor = Dim, ActiveLinkColor = Mint, Location = new Point(24, 506), AutoSize = true };
        fresh.Click += (_, _) =>
        {
            if (MessageBox.Show("Make a new code? Your phone will need to pair again.", Text, MessageBoxButtons.OKCancel) != DialogResult.OK) return;
            ch = new Channel(SaveCode(Channel.NewCode())); code.Text = ch.Pretty; Restart();
        };
        Controls.Add(fresh);

        tray.Icon = Icon ?? SystemIcons.Application;
        tray.Text = "Bot Remote Helper"; tray.Visible = true;
        tray.DoubleClick += (_, _) => Reveal();
        var menu = new ContextMenuStrip();
        menu.Items.Add("Open", null, (_, _) => Reveal());
        menu.Items.Add("Quit", null, (_, _) => { quitting = true; Close(); if (!IsDisposed) Application.Exit(); });
        tray.ContextMenuStrip = menu;

        if (shot)
        {
            online = true;
            Shown += async (_, _) =>
            {
                Render(); await Task.Delay(1500);
                using var bmp = new Bitmap(Width, Height);
                DrawToBitmap(bmp, new Rectangle(0, 0, Width, Height)); bmp.Save("helper.png");
                quitting = true; Close();
            };
            return;
        }
        // first run: turn on start-up so remote control survives a restart
        var marker = Path.Combine(Dir, "first-run");
        if (!File.Exists(marker)) { File.WriteAllText(marker, ""); startup.Checked = true; }
        else if (startup.Checked) SetStartup(true); // keep the path right if the file was moved
        ApplyAwake();
        Restart();

        var tick = new System.Windows.Forms.Timer { Interval = 3000 };
        var n = 0;
        tick.Tick += async (_, _) =>
        {
            if (n++ % 5 == 0) { try { problem = await Bots.Problem(); } catch { } if (problem is null) bots.EnsureScanning(); }
            Render();
        };
        tick.Start();
    }

    protected override void SetVisibleCore(bool v)
    {
        if (hideFirst) { hideFirst = false; if (!IsHandleCreated) CreateHandle(); v = false; }
        base.SetVisibleCore(v);
    }

    void Restart()
    {
        stop.Cancel(); stop = new();
        var r = new Relay(ch, bots, v => online = v, (t, ok) =>
        {
            lock (recent) { recent.Insert(0, $"{DateTime.Now:HH:mm}   {(ok ? "✓" : "✕")}  {t}"); if (recent.Count > 4) recent.RemoveAt(4); }
        });
        var token = stop.Token;
        _ = Task.Run(() => r.Run(token));
    }

    void Render()
    {
        status.Text = problem ?? (online ? "● Online and ready" : "● Connecting to the internet…");
        status.ForeColor = problem is null && online ? Mint : Warn;
        var b = bots.Snapshot();
        bot.Text = b.Count == 0 ? "No Bot found yet. Close the SwitchBot app, or move the PC closer."
            : string.Join("\n", b.Take(3).Select(x => $"Bot {x.id[^5..]}    battery {x.battery}%    {(x.rssi > -70 ? "strong" : x.rssi > -85 ? "fair" : "weak")} signal"));
        lock (recent) if (recent.Count > 0) activity.Text = string.Join("\n", recent);
    }

    void ApplyAwake() => SetThreadExecutionState(awake.Checked ? 0x80000001u : 0x80000000u);
    void Reveal() { Show(); WindowState = FormWindowState.Normal; Activate(); }

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        if (!quitting && e.CloseReason == CloseReason.UserClosing)
        {
            e.Cancel = true; Hide();
            tray.ShowBalloonTip(3000, "Still running", "Bot Remote Helper keeps working here, next to the clock.", ToolTipIcon.None);
            return;
        }
        tray.Visible = false; stop.Cancel();
        base.OnFormClosing(e);
    }

    Label Add(string t, int x, int y, int w, int h, float size, Color c, bool bold = false)
    {
        var l = new Label { Text = t, Location = new Point(x, y), Size = new Size(w, h), ForeColor = c, UseMnemonic = false, Font = new Font(bold ? "Segoe UI Semibold" : "Segoe UI", size) };
        Controls.Add(l); return l;
    }

    CheckBox Check(string t, int y)
    {
        var c = new CheckBox { Text = t, Location = new Point(24, y), AutoSize = true };
        Controls.Add(c); return c;
    }

    static bool IsStartup() { using var k = Registry.CurrentUser.OpenSubKey(RunKey); return k?.GetValue(RunName) is not null; }
    static void SetStartup(bool on)
    {
        using var k = Registry.CurrentUser.CreateSubKey(RunKey);
        if (on) k.SetValue(RunName, $"\"{Environment.ProcessPath}\" --tray"); else k.DeleteValue(RunName, false);
    }

    static string? LoadCode()
    {
        try { return Encoding.UTF8.GetString(ProtectedData.Unprotect(File.ReadAllBytes(CodeFile), null, DataProtectionScope.CurrentUser)); }
        catch { return null; }
    }
    static string SaveCode(string c)
    {
        Directory.CreateDirectory(Dir);
        File.WriteAllBytes(CodeFile, ProtectedData.Protect(Encoding.UTF8.GetBytes(c), null, DataProtectionScope.CurrentUser));
        return c;
    }
}
