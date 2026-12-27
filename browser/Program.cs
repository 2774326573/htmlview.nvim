using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

record Layout(int X, int Y, int W, int H, bool Show);
record Command(string Action, string? Url, Layout? Bounds, JsonElement? Value, int Request, string? ChromeProfile);

static class Program
{
    internal static void Report(object value) => Console.WriteLine(JsonSerializer.Serialize(value));

    [STAThread]
    static int Main(string[] args)
    {
        if (args.Length != 0 && args[0].StartsWith("chrome-extension:", StringComparison.Ordinal))
            return args[0] == NativeBridge.Origin ? NativeBridge.RunHost().GetAwaiter().GetResult() : 2;
        if (args.Length != 2) return 2;
        ApplicationConfiguration.Initialize();
        Console.InputEncoding = Console.OutputEncoding = new UTF8Encoding(false);
        var profileDir = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "htmlview.nvim", "webview-profile");
        Directory.CreateDirectory(profileDir);
        try
        {
            var terminal = Process.GetProcessById(int.Parse(args[0]));
            if (terminal.ProcessName != "wezterm-gui") throw new Exception("Expected a local WezTerm GUI");
            using var panel = new BrowserPanel(terminal, args[1], profileDir);
            panel.Start();
            Application.Run();
            return 0;
        }
        catch (Exception e)
        {
            Report(new { error = e.Message });
            return 1;
        }
    }
}

sealed partial class BrowserPanel : Panel
{
    [DllImport("user32.dll", SetLastError = true)] static extern nint SetParent(nint child, nint parent);
    [DllImport("user32.dll")] static extern nint GetParent(nint child);
    [DllImport("user32.dll")] static extern nint SetFocus(nint hwnd);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(nint hwnd);
    [DllImport("user32.dll")] static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] static extern bool IsWindow(nint hwnd);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(nint hwnd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(nint hwnd, StringBuilder text, int size);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(nint hwnd, out uint pid);
    delegate bool EnumProc(nint hwnd, nint param);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc callback, nint param);

    readonly WebView2 web = new() { Dock = DockStyle.Fill };
    readonly System.Windows.Forms.Timer timer = new() { Interval = 120 };
    readonly nint parent;
    readonly string marker;
    readonly string profile;
    Layout layout = new(0, 0, 0, 0, false);
    string? pendingNavigation;
    bool ready, webFocused;
    double? manualZoom;
    double currentZoom = 1.0;
    double? lastCursorX, lastCursorY;
    long lastEscTick;
    ChromeCast? projection;
    (CoreWebView2ContextMenuRequestedEventArgs Args, CoreWebView2Deferral Deferral)? pendingMenu;
    static readonly string Home = new Uri(Path.Combine(AppContext.BaseDirectory, "demo.html")).AbsoluteUri;
    string LocationText => web.Source == null || web.Source.AbsoluteUri == Home ? "htmlview://home" : web.Source.AbsoluteUri;

    static string Title(nint hwnd)
    {
        var title = new StringBuilder(512);
        GetWindowText(hwnd, title, title.Capacity);
        return title.ToString();
    }

    public BrowserPanel(Process process, string marker, string profile)
    {
        this.profile = profile;
        this.marker = marker;
        nint host = 0;
        // Title updates propagate asynchronously through the terminal.
        for (int attempt = 0; host == 0 && attempt < 24; attempt++)
        {
            EnumWindows((hwnd, _) =>
            {
                GetWindowThreadProcessId(hwnd, out var pid);
                if (pid != process.Id || !Title(hwnd).Contains(marker)) return true;
                host = hwnd;
                return false;
            }, 0);
            if (host == 0) Thread.Sleep(100);
        }
        if (host == 0) throw new Exception("Cannot find the WezTerm tab. Keep it active and retry :Browser.");
        parent = host;
        Visible = false;
        BackColor = Color.FromArgb(24, 28, 42);
        SetParent(Handle, parent);
        if (GetParent(Handle) != parent) throw new Exception("Failed to attach browser to WezTerm");

        Controls.Add(web);
        web.KeyDown += (_, e) =>
        {
            bool address = e.Control && e.KeyCode == Keys.L;
            if (e.KeyCode == Keys.Escape)
            {
                long now = Environment.TickCount64;
                if (lastEscTick != 0 && now - lastEscTick <= 800)
                {
                    lastEscTick = 0;
                    e.Handled = true;
                    BeginInvoke(ReturnToEditor);
                }
                else
                {
                    lastEscTick = now;
                }
                return;
            }
            lastEscTick = 0;
            if (address || (e.Control && e.KeyCode == Keys.OemOpenBrackets))
            {
                e.Handled = true;
                BeginInvoke(() =>
                {
                    ReturnToEditor();
                    if (address) Program.Report(new { promptAddress = true });
                });
            }
        };
        timer.Tick += (_, _) => SyncVisibility();
    }

    void SyncVisibility()
    {
        if (!IsWindow(parent)) { Application.ExitThread(); return; }
        var current = Title(parent).Contains(marker);
        if (projection != null)
        {
            Visible = false;
            try { projection.Sync(layout, current); }
            catch (Exception e) { Program.Report(new { error = e.Message }); Application.ExitThread(); }
            return;
        }
        if (Visible && layout.Show && !current) Program.Report(new { titleLost = true });
        Visible = layout.Show && current;
        // Keyboard focus can move to Chromium's child HWND while the wrapper loses focus.
        if (webFocused != web.ContainsFocus)
        {
            webFocused = web.ContainsFocus;
            Program.Report(new { webFocused });
        }
    }

    void ReturnToEditor()
    {
        if (!IsWindow(parent)) return;
        uint targetThread = GetWindowThreadProcessId(parent, out _);
        uint currentThread = GetCurrentThreadId();
        bool attached = targetThread != 0 && targetThread != currentThread && AttachThreadInput(currentThread, targetThread, true);
        try
        {
            SetForegroundWindow(parent);
            SetFocus(parent);
        }
        finally
        {
            if (attached) AttachThreadInput(currentThread, targetThread, false);
        }
        lastEscTick = 0;
        SyncVisibility();
        if (web.ContainsFocus && Visible)
        {
            // A Chromium child may still own focus after SetFocus across threads.
            web.Enabled = false;
            try { SetFocus(parent); }
            finally { web.Enabled = true; }
            SyncVisibility();
            if (web.ContainsFocus) Program.Report(new { warning = "网页仍有焦点，请点击 Neovim 状态栏" });
        }
    }

    static List<object> SerializeMenuItems(IList<CoreWebView2ContextMenuItem> items)
    {
        var list = new List<object>();
        foreach (var item in items)
        {
            if (item.Kind == CoreWebView2ContextMenuItemKind.Separator) continue;
            var label = item.Label.Replace("&", "");
            var children = item.Kind == CoreWebView2ContextMenuItemKind.Submenu
                ? SerializeMenuItems(item.Children)
                : null;
            list.Add(new
            {
                id = item.CommandId,
                label,
                enabled = item.IsEnabled,
                children = children is { Count: > 0 } ? children : null,
            });
        }
        return list;
    }

    void CompleteMenu(int? commandId)
    {
        if (pendingMenu is not { } menu) return;
        pendingMenu = null;
        try
        {
            menu.Args.Handled = true;
            if (commandId is int id && id >= 0)
                menu.Args.SelectedCommandId = id;
        }
        finally
        {
            menu.Deferral.Complete();
        }
    }

    static readonly string ControlsScript = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "controls.js"));
    async Task ShowPageMenu()
    {
        if (!Visible || !web.Visible) return;
        var point = web.PointToClient(Cursor.Position);
        if (!web.ClientRectangle.Contains(point))
            point = new Point(web.Width / 2, web.Height / 2);

        var core = web.CoreWebView2;
        using var metrics = JsonDocument.Parse(await core.CallDevToolsProtocolMethodAsync("Page.getLayoutMetrics", "{}"));
        var viewport = metrics.RootElement.GetProperty("cssVisualViewport");
        double x = point.X * viewport.GetProperty("clientWidth").GetDouble() / web.Width;
        double y = point.Y * viewport.GetProperty("clientHeight").GetDouble() / web.Height;
        foreach (var type in new[] { "mousePressed", "mouseReleased" })
        {
            var evt = new { type, x, y, button = "right", buttons = type == "mousePressed" ? 2 : 0, clickCount = 1 };
            await core.CallDevToolsProtocolMethodAsync("Input.dispatchMouseEvent", JsonSerializer.Serialize(evt));
        }
    }

    async Task PageCommand(Command cmd)
    {
        var argument = JsonSerializer.Serialize(new { action = cmd.Action, value = cmd.Value });
        string expression = $"({ControlsScript})({argument})";
        string result;
        if (cmd.Action is "media" or "cursor")
        {
            // Treat an explicit editor keypress as the user's gesture (media playback / clipboard copy).
            var request = new { expression, userGesture = true, returnByValue = true, awaitPromise = true };
            using var reply = JsonDocument.Parse(await web.CoreWebView2.CallDevToolsProtocolMethodAsync(
                "Runtime.evaluate", JsonSerializer.Serialize(request)));
            if (!reply.RootElement.GetProperty("result").TryGetProperty("value", out var value))
            {
                if (cmd.Action == "media")
                    Program.Report(new { warning = "Media command unavailable on this page" });
                return;
            }
            result = value.GetRawText();
        }
        else result = await web.CoreWebView2.ExecuteScriptAsync(expression);
        using var doc = JsonDocument.Parse(result);
        var root = doc.RootElement;
        if (root.ValueKind != JsonValueKind.Object) return;
        if (root.TryGetProperty("editing", out var edit) && edit.ValueKind == JsonValueKind.True) web.Focus();
        if (cmd.Action == "cursor"
            && root.TryGetProperty("cursorX", out var cxProp) && cxProp.TryGetDouble(out var cx)
            && root.TryGetProperty("cursorY", out var cyProp) && cyProp.TryGetDouble(out var cy))
        {
            double sx = lastCursorX ?? cx;
            double sy = lastCursorY ?? cy;
            double dist = Math.Sqrt((cx - sx) * (cx - sx) + (cy - sy) * (cy - sy));
            int steps = Math.Clamp((int)Math.Ceiling(dist / 8.0), 1, 8);
            for (int i = 1; i <= steps; i++)
            {
                double t = (double)i / steps;
                double ix = sx + (cx - sx) * t;
                double iy = sy + (cy - sy) * t;
                var moveEvt = new { type = "mouseMoved", x = ix, y = iy, button = "none", buttons = 0 };
                await web.CoreWebView2.CallDevToolsProtocolMethodAsync(
                    "Input.dispatchMouseEvent", JsonSerializer.Serialize(moveEvt));
            }
            lastCursorX = cx;
            lastCursorY = cy;
        }
        // Whitelist fields so a web page cannot emit UI commands through the host protocol.
        var data = new Dictionary<string, object?> { ["response"] = cmd.Request };
        foreach (var key in new[] { "scrollX", "scrollY", "hints", "mediaTime", "copied" })
            if (root.TryGetProperty(key, out var n) && n.ValueKind == JsonValueKind.Number && n.TryGetDouble(out var number))
                data[key] = number;
        foreach (var key in new[] { "paused", "muted" })
            if (root.TryGetProperty(key, out var flag) && flag.ValueKind is JsonValueKind.True or JsonValueKind.False)
                data[key] = flag.GetBoolean();
        if (root.TryGetProperty("missing", out var missing) && missing.ValueKind == JsonValueKind.True)
            data["warning"] = "No matching control in the visible page";
        Program.Report(data);
    }

    static bool Allowed(string url) => Uri.TryCreate(url, UriKind.Absolute, out var uri) &&
        (uri.Scheme is "http" or "https" || (uri.IsFile && !uri.IsUnc));

    void Navigate(string url)
    {
        if (!ready) { pendingNavigation = url; return; }
        url = url.Trim();
        if (url is "" or "htmlview://home")
        {
            web.CoreWebView2.Navigate(Home);
            return;
        }
        if (!url.Contains("://"))
            url = url.StartsWith("localhost:") || url.StartsWith("127.0.0.1:") ? "http://" + url : "https://" + url;
        if (Allowed(url)) web.CoreWebView2.Navigate(url);
        else Program.Report(new { warning = "Use an HTTP(S) URL or local HTML file" });
    }

    public void Start()
    {
        // Only the UI thread touches the controls. EOF also handles a crashed editor.
        _ = Task.Run(() =>
        {
            try
            {
                while (Console.ReadLine() is string line)
                {
                    var cmd = JsonSerializer.Deserialize<Command>(line)!;
                    if (cmd.Action == "quit") break;
                    BeginInvoke(() => Execute(cmd));
                }
            }
            catch (Exception e) { Program.Report(new { error = e.Message }); }
            finally { if (!IsDisposed) BeginInvoke(Application.ExitThread); }
        });
        timer.Start();
    }

    void ApplyZoom()
    {
        if (!ready || web.CoreWebView2 == null) return;
        double zoom;
        if (manualZoom is double m)
        {
            zoom = Math.Clamp(m, 0.5, 2.5);
        }
        else
        {
            double scale = DeviceDpi > 0 ? DeviceDpi / 96.0 : 1.0;
            double logicalWidth = ClientSize.Width / scale;
            zoom = logicalWidth > 0 && logicalWidth < 1100
                ? Math.Clamp(logicalWidth / 1100.0, 0.7, 1.0)
                : 1.0;
        }
        if (Math.Abs(web.ZoomFactor - zoom) > 0.01)
        {
            web.ZoomFactor = zoom;
            currentZoom = zoom;
            Program.Report(new { zoom = Math.Round(zoom, 2) });
        }
    }

    async void Execute(Command cmd)
    {
        try
        {
            if (cmd.Bounds is Layout b)
            {
                layout = b;
                Bounds = new Rectangle(b.X, b.Y, b.W, b.H);
                PerformLayout();
                if (projection == null)
                {
                    web.Bounds = ClientRectangle;
                    ApplyZoom();
                }
                SyncVisibility();
                if (projection != null) Program.Report(new { bounds = layout, visible = layout.Show });
                else Program.Report(new { attached = GetParent(Handle) == parent, visible = IsWindowVisible(Handle), shown = IsWindowVisible(web.Handle), bounds = layout });
            }
            if (cmd.Action is "init" or "open")
            {
                projection?.Dispose();
                projection = null;
                if (cmd.ChromeProfile != null)
                {
                    if (ready && web.CoreWebView2 != null) web.CoreWebView2.Navigate("about:blank");
                    projection = new ChromeCast(parent, Handle, cmd.ChromeProfile, cmd.Url!);
                    Program.Report(new { chrome = true, extension = false, chromeTitle = "", url = cmd.Url, webFocused = false, projected = false });
                    SyncVisibility();
                    return;
                }
                Program.Report(new { chrome = false, extension = false, webFocused = false });
                SyncVisibility();
            }
            if (projection != null) { projection.Execute(cmd); return; }
            if ((cmd.Action == "init" || cmd.Action == "open") && !ready && web.CreationProperties == null)
            {
                web.CreationProperties = new CoreWebView2CreationProperties { UserDataFolder = profile, IsInPrivateModeEnabled = false };
                await web.EnsureCoreWebView2Async();
                var core = web.CoreWebView2;
                core.Settings.AreHostObjectsAllowed = false;
                core.ContextMenuRequested += (_, e) =>
                {
                    CompleteMenu(null);
                    var items = SerializeMenuItems(e.MenuItems);
                    selectedText = e.ContextMenuTarget.HasSelection ? e.ContextMenuTarget.SelectionText : "";
                    if (!string.IsNullOrWhiteSpace(selectedText))
                        items.Insert(0, new { id = -21, label = "离线翻译选中文字", enabled = true });
                    if (items.Count == 0)
                    {
                        e.Handled = true;
                        return;
                    }
                    e.Handled = true;
                    pendingMenu = (e, e.GetDeferral());
                    ReturnToEditor();
                    Program.Report(new
                    {
                        menuItems = items.Count,
                        menuKind = e.ContextMenuTarget.Kind.ToString(),
                        menu = new { kind = e.ContextMenuTarget.Kind.ToString(), items },
                    });
                };
                void ReportAudio() => Program.Report(new { audioPlaying = core.IsDocumentPlayingAudio, hostMuted = core.IsMuted });
                core.IsDocumentPlayingAudioChanged += (_, _) => ReportAudio();
                core.IsMutedChanged += (_, _) => ReportAudio();
                ReportAudio();
                await InstallReturnKeys(core);
                core.Settings.IsPasswordAutosaveEnabled = false;
                core.Settings.IsGeneralAutofillEnabled = false;
                core.PermissionRequested += (_, e) => e.State = CoreWebView2PermissionState.Deny;
                core.DownloadStarting += Download;
                core.IsDefaultDownloadDialogOpenChanged += (_, _) =>
                {
                    if (!core.IsDefaultDownloadDialogOpen) return;
                    core.CloseDefaultDownloadDialog();
                    BeginInvoke(() =>
                    {
                        ReturnToEditor();
                        Program.Report(new { showDownloads = true });
                    });
                };
                core.NavigationStarting += (_, e) => e.Cancel = e.Uri != "about:blank" && !Allowed(e.Uri);
                core.NewWindowRequested += (_, e) => { e.Handled = true; if (Allowed(e.Uri)) Navigate(e.Uri); };
                core.NavigationStarting += (_, _) => Program.Report(new { cancelTranslations = true });
                core.SourceChanged += (_, _) => { if (projection == null) Program.Report(new { url = LocationText }); };
                core.DocumentTitleChanged += (_, _) => Program.Report(new { title = core.DocumentTitle });
                void ReportMatches() => Program.Report(new { matches = core.Find.MatchCount, match = core.Find.ActiveMatchIndex });
                core.Find.MatchCountChanged += (_, _) => ReportMatches();
                core.Find.ActiveMatchIndexChanged += (_, _) => ReportMatches();
                core.NavigationCompleted += (_, e) =>
                {
                    if (projection != null) return;
                    Program.Report(new { url = LocationText });
                    Program.Report(new { loaded = e.IsSuccess, status = e.WebErrorStatus.ToString(), title = core.DocumentTitle,
                        viewWidth = web.Width, viewHeight = web.Height, shown = IsWindowVisible(web.Handle) });
                };
                ready = true;
                ApplyZoom();
                Navigate(pendingNavigation ?? cmd.Url ?? "");
                pendingNavigation = null;
                return;
            }
            if (cmd.Action == "open") { Navigate(cmd.Url ?? ""); return; }
            if (!ready) return;
            switch (cmd.Action)
            {
                case "back": if (web.CanGoBack) web.GoBack(); break;
                case "forward": if (web.CanGoForward) web.GoForward(); break;
                case "reload": web.Reload(); break;
                case "find":
                    var options = web.CoreWebView2.Environment.CreateFindOptions();
                    options.FindTerm = cmd.Value!.Value.GetString();
                    options.SuppressDefaultFindDialog = true;
                    options.ShouldHighlightAllMatches = true;
                    await web.CoreWebView2.Find.StartAsync(options);
                    break;
                case "next": web.CoreWebView2.Find.FindNext(); break;
                case "previous": web.CoreWebView2.Find.FindPrevious(); break;
                case "clear": web.CoreWebView2.Find.Stop(); break;
                case "context": await ShowPageMenu(); break;
                case "menuPick":
                    int? pickId = cmd.Value is { ValueKind: JsonValueKind.Number } v && v.TryGetInt32(out var parsedId)
                        ? parsedId
                        : null;
                    CompleteMenu(pickId == -21 ? null : pickId);
                    if (pickId == -21) Program.Report(new { translateSelection = selectedText });
                    selectedText = "";
                    break;
                case "translations":
                    await TranslatePage(cmd.Value!.Value);
                    break;
                case "saveReply":
                    SaveReply(cmd.Value!.Value);
                    break;
                case "downloads":
                    Process.Start(new ProcessStartInfo("explorer.exe", "shell:Downloads") { UseShellExecute = true });
                    break;
                case "media": case "scroll": case "scrollTargets": case "pickScroll": case "resetScroll": case "cursor": case "input": case "hints": case "pick": case "prefix": case "cancel":
                    await PageCommand(cmd);
                    break;
                case "zoom":
                    if (cmd.Value is { ValueKind: JsonValueKind.String } s && s.GetString() == "reset")
                    {
                        manualZoom = null;
                    }
                    else if (cmd.Value is { ValueKind: JsonValueKind.Number } n && n.TryGetDouble(out var delta))
                    {
                        double baseZoom = manualZoom ?? currentZoom;
                        manualZoom = Math.Clamp(Math.Round(baseZoom + delta, 2), 0.5, 2.5);
                    }
                    ApplyZoom();
                    break;
                case "focus":
                    web.Focus();
                    SyncVisibility();
                    break;
            }
        }
        catch (Exception e)
        {
            if (ready) Program.Report(new { warning = e.Message });
            else { Program.Report(new { error = e.Message }); Application.ExitThread(); }
        }
    }

    protected override void WndProc(ref Message m)
    {
        if (m.Msg == 0x0312 && m.WParam == ChromeCast.ReturnKey)
        {
            projection?.ReturnToEditor();
            return;
        }
        base.WndProc(ref m);
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) { CompleteMenu(null); timer.Dispose(); projection?.Dispose(); }
        base.Dispose(disposing);
    }
}
