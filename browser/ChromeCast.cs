using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

// Project a dedicated Chrome app window. No debugging port or profile copying.
sealed class ChromeCast : IDisposable
{
    [DllImport("user32.dll")] static extern bool ScreenToClient(nint hwnd, ref Point pt);
    [DllImport("user32.dll")] static extern nint GetWindow(nint hwnd, uint command);
    delegate bool EnumProc(nint hwnd, nint param);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc callback, nint param);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(nint hwnd, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(nint hwnd, StringBuilder text, int size);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(nint hwnd);
    [DllImport("user32.dll")] static extern bool IsIconic(nint hwnd);
    [DllImport("user32.dll")] static extern nint GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(nint hwnd);
    [DllImport("user32.dll")] static extern bool ClientToScreen(nint hwnd, ref Point pt);
    [DllImport("user32.dll")] static extern bool SetWindowPos(nint hwnd, nint after, int x, int y, int width, int height, uint flags);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(nint hwnd, int show);
    [DllImport("user32.dll")] static extern nint SetWindowLongPtrW(nint hwnd, int index, nint value);
    [DllImport("user32.dll")] static extern bool PostMessageW(nint hwnd, int msg, nint w, nint l);
    [DllImport("user32.dll")] static extern bool RegisterHotKey(nint hwnd, int id, uint modifiers, uint key);
    [DllImport("user32.dll")] static extern bool UnregisterHotKey(nint hwnd, int id);
    [DllImport("user32.dll")] static extern uint MapVirtualKeyW(uint code, uint type);

    internal const int ReturnKey = 715;
    readonly nint terminal, receiver;
    readonly NativeBridge bridge;
    bool registered;
    readonly string tag = "HTMLView-" + Guid.NewGuid().ToString("N");
    readonly Stopwatch age = Stopwatch.StartNew();
    nint source;
    uint pid;
    bool hidden, native;
    nint oldOwner;
    string lastTitle = "";
    Rectangle bounds;

    public ChromeCast(nint terminal, nint receiver, string profile, string target)
    {
        this.terminal = terminal;
        this.receiver = receiver;
        if (!Regex.IsMatch(profile, @"\A(Default|Profile [0-9]+)\z") ||
            !Directory.Exists(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "Google", "Chrome", "User Data", profile)))
            throw new ArgumentException("Unknown Chrome profile");
        var url = new Uri(target);
        if (url.Scheme is not ("https" or "http") || url.UserInfo.Length != 0)
            throw new ArgumentException("Chrome requires an HTTP(S) URL");
        var exe = new[] { Environment.SpecialFolder.ProgramFiles, Environment.SpecialFolder.ProgramFilesX86,
            Environment.SpecialFolder.LocalApplicationData }
            .Select(folder => Path.Combine(Environment.GetFolderPath(folder), "Google", "Chrome", "Application", "chrome.exe"))
            .FirstOrDefault(File.Exists) ?? throw new FileNotFoundException("Chrome not found");
        var launcher = new Uri(Path.Combine(AppContext.BaseDirectory, "launch.html")).AbsoluteUri;
        var command = new ProcessStartInfo(exe) { UseShellExecute = false };
        command.ArgumentList.Add("--profile-directory=" + profile);
        command.ArgumentList.Add("--app=" + launcher + "#id=" + tag[9..] + "&url=" + Uri.EscapeDataString(url.AbsoluteUri));
        bridge = new NativeBridge(tag[9..], () =>
        {
            if (!hidden && GetForegroundWindow() == terminal) ActivateChrome();
        });
        try { Process.Start(command)?.Dispose(); }
        catch { bridge.Dispose(); throw; }
    }

    static string Title(nint hwnd)
    {
        var text = new StringBuilder(512);
        GetWindowText(hwnd, text, text.Capacity);
        return text.ToString();
    }

    bool Owned()
    {
        if (source == 0) return false;
        GetWindowThreadProcessId(source, out var current);
        return current != 0 && current == pid;
    }

    bool Attach()
    {
        EnumWindows((hwnd, _) =>
        {
            if (!IsWindowVisible(hwnd) || !Title(hwnd).Contains(tag, StringComparison.Ordinal)) return true;
            GetWindowThreadProcessId(hwnd, out var id);
            try
            {
                using var process = Process.GetProcessById((int)id);
                if (process.ProcessName != "chrome") return true;
            }
            catch (ArgumentException) { return true; }
            source = hwnd;
            pid = id;
            return false;
        }, 0);
        if (!Owned()) return false;
        // Ownership keeps Chrome visible without taking keyboard focus away from WezTerm.
        oldOwner = SetWindowLongPtrW(source, -8, terminal);
        if (GetWindow(source, 4) != terminal) throw new Exception("Could not dock the new Chrome app window.");
        if (GetForegroundWindow() == source) SetForegroundWindow(terminal);
        return true;
    }

    public void Sync(Layout layout, bool active)
    {
        if (source == 0 && !Attach())
        {
            if (age.Elapsed.TotalSeconds > 9) throw new TimeoutException("Chrome window not found. Check the selected profile.");
            return;
        }
        if (!Owned()) { Program.Report(new { close = true }); Application.ExitThread(); return; }
        bool hide = !active || !layout.Show || IsIconic(terminal);
        if (hide != hidden)
        {
            if (hide && !active) Program.Report(new { titleLost = true });
            hidden = hide;
            ShowWindowAsync(source, hide ? 0 : 4);
            Program.Report(new { visible = !hide });
        }
        if (hide) { TrackFocus(false); return; }
        Point origin = new(layout.X, layout.Y);
        ClientToScreen(terminal, ref origin);
        var area = new Rectangle(origin, new Size(layout.W, layout.H));
        if (area != bounds)
        {
            bounds = area;
            if (IsIconic(source)) ShowWindowAsync(source, 4);
            SetWindowPos(source, 0, origin.X, origin.Y, layout.W, layout.H, 0x14);
            Program.Report(new { projected = true, width = layout.W, height = layout.H, attached = true, visible = true });
        }
        TrackFocus(GetForegroundWindow() == source);
        var title = Title(source);
        if (title != lastTitle && !title.Contains(tag))
        {
            lastTitle = title;
            Program.Report(new { chromeTitle = title, loaded = true, visible = IsWindowVisible(source), native });
        }
    }

    void TrackFocus(bool focused)
    {
        if (focused == native) return;
        native = focused;
        // Reserve Ctrl+[ only while our dedicated Chrome window has focus.
        if (native) registered = RegisterHotKey(receiver, ReturnKey, 0x4002, (uint)Keys.OemOpenBrackets);
        else if (registered) { UnregisterHotKey(receiver, ReturnKey); registered = false; }
        Program.Report(new { webFocused = native, returnKey = registered });
    }

    public void ReturnToEditor()
    {
        if (Owned() && GetForegroundWindow() == source) SetForegroundWindow(terminal);
        TrackFocus(false);
    }

    void ActivateChrome()
    {
        if (!Owned()) return;
        SetForegroundWindow(source);
    }

    static nint PointParam(Point p) => (nint)((p.X & 0xffff) | (p.Y << 16));

    void Wheel(int delta, bool horizontal)
    {
        var pt = new Point(bounds.Left + bounds.Width / 2, bounds.Top + bounds.Height / 2);
        PostMessageW(source, horizontal ? 0x20E : 0x20A, (nint)(delta << 16), PointParam(pt));
    }

    async void Key(Keys key)
    {
        bool restore = GetForegroundWindow() == terminal;
        if (restore && !SetForegroundWindow(source)) return;
        int scan = (int)MapVirtualKeyW((uint)key, 0);
        int flags = (scan << 16) | 1;
        if (key is Keys.Home or Keys.End or Keys.Left or Keys.Right) flags |= 1 << 24;
        PostMessageW(source, 0x100, (int)key, flags);
        PostMessageW(source, 0x101, (int)key, flags | unchecked((int)0xc0000000));
        if (restore)
        {
            await Task.Delay(80);
            if (Owned() && GetForegroundWindow() == source) SetForegroundWindow(terminal);
        }
    }

    public void Execute(Command cmd)
    {
        if (!Owned() || hidden || bridge.TrySend(cmd)) return;
        switch (cmd.Action)
        {
            case "focus": case "input": ActivateChrome(); break;
            case "reload": Key(Keys.F5); break;
            case "back": case "forward":
                PostMessageW(source, 0x319, source, (cmd.Action == "back" ? 1 : 2) << 16);
                break;
            case "scroll":
                var v = cmd.Value!.Value;
                if (v.TryGetProperty("edge", out var edge)) Key(edge.GetString() == "top" ? Keys.Home : Keys.End);
                else
                {
                    var pages = v.GetProperty("pages").GetDouble();
                    int x = v.GetProperty("x").GetInt32(), y = v.GetProperty("y").GetInt32();
                    if (pages != 0) y = (int)(pages * bounds.Height);
                    Wheel(Math.Clamp(x == 0 ? -y : x, -16000, 16000), x != 0);
                }
                break;
            case "context":
                var point = Cursor.Position;
                if (!bounds.Contains(point)) point = new Point(bounds.Left + bounds.Width / 2, bounds.Top + bounds.Height / 2);
                ActivateChrome();
                ScreenToClient(source, ref point);
                PostMessageW(source, 0x204, 2, PointParam(point));
                PostMessageW(source, 0x205, 0, PointParam(point));
                break;
            case "media":
                var arg = cmd.Value!.Value;
                Key(arg.ValueKind == JsonValueKind.Number ? (arg.GetInt32() > 0 ? Keys.Right : Keys.Left)
                    : arg.GetString() == "mute" ? Keys.M : Keys.K);
                break;
            case "find": case "hints":
                Program.Report(new { warning = "Chrome 投屏中请按 i 进入网页，Ctrl+[ 返回 Neovim" });
                break;
        }
    }

    public void Dispose()
    {
        bridge.Dispose();
        TrackFocus(false);
        // Handle q immediately after launch, before the next layout tick.
        if (source == 0 && age.ElapsedMilliseconds < 2000)
        {
            while (age.ElapsedMilliseconds < 2000 && !Attach()) Thread.Sleep(30);
        }
        if (Owned())
        {
            SetWindowLongPtrW(source, -8, oldOwner);
            if (hidden) ShowWindowAsync(source, 4);
            PostMessageW(source, 0x10, 0, 0);
            source = 0;
        }
    }
}
