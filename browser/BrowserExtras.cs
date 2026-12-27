using Microsoft.Web.WebView2.Core;
using System.Text.Json;
using System.Diagnostics;

sealed partial class BrowserPanel
{
    async Task InstallReturnKeys(CoreWebView2 core)
    {
        // Only a trusted keyboard event can use this per-session capability.
        var token = Guid.NewGuid().ToString("N");
        void Receive(object? sender, CoreWebView2WebMessageReceivedEventArgs args)
        {
            if (args.WebMessageAsJson != JsonSerializer.Serialize(token) ||
                !Visible || !web.ContainsFocus || projection != null) return;
            BeginInvoke(ReturnToEditor);
        }
        core.Settings.IsWebMessageEnabled = true;
        core.WebMessageReceived += Receive;
        core.FrameCreated += (_, e) => e.Frame.WebMessageReceived += Receive;
        await core.AddScriptToExecuteOnDocumentCreatedAsync($$"""
            (() => {
              const notify = window.chrome.webview.postMessage.bind(window.chrome.webview);
              let last = -Infinity;
              window.addEventListener("blur", () => { last = -Infinity; });
              window.addEventListener("keydown", e => {
                if (!e.isTrusted || e.repeat || e.isComposing) return;
                const escape = e.key === "Escape";
                const back = e.ctrlKey && !e.altKey && (e.code === "BracketLeft" || e.key === "[");
                const twice = escape && e.timeStamp - last <= 800;
                last = escape ? e.timeStamp : -Infinity;
                if (!twice && !back) return;
                last = -Infinity;
                e.preventDefault();
                e.stopImmediatePropagation();
                document.activeElement?.blur?.();
                notify("{{token}}");
              }, true);
            })();
            """);
    }

    string selectedText = "";
    static readonly Lazy<string> Translator = new(() =>
        File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "translate.js")));

    async Task TranslatePage(JsonElement request)
    {
        var id = request.GetProperty("id").GetInt32();
        var op = request.GetProperty("op");
        var value = await web.CoreWebView2.ExecuteScriptAsync(
            $"({Translator.Value})({op.GetRawText()}, {request.GetRawText()})");
        if (op.GetString() != "reset")
            Program.Report(new { translationId = id, paragraph = JsonSerializer.Deserialize<string>(value) });
    }

    internal static string AvailableName(string directory, string name)
    {
        var path = Path.Combine(directory, name);
        for (int i = 1; File.Exists(path) || Directory.Exists(path); i++)
            path = Path.Combine(directory, $"{Path.GetFileNameWithoutExtension(name)} ({i}){Path.GetExtension(name)}");
        return path;
    }

    TaskCompletionSource<string?>? pendingSave;
    int saveId;

    void SaveReply(JsonElement reply)
    {
        if (reply.GetProperty("id").GetInt32() == saveId)
            pendingSave?.TrySetResult(reply.TryGetProperty("path", out var path) ? path.GetString() : null);
    }

    async void Download(object? sender, CoreWebView2DownloadStartingEventArgs e)
    {
        e.Handled = true;
        if (pendingSave != null || !Visible)
        {
            e.Cancel = true;
            Program.Report(new { warning = "请先完成当前下载选择，并保持网页可见" });
            return;
        }
        var deferral = e.GetDeferral();
        var choice = new TaskCompletionSource<string?>(TaskCreationOptions.RunContinuationsAsynchronously);
        pendingSave = choice;
        try
        {
            var dir = web.CoreWebView2.Profile.DefaultDownloadFolderPath;
            var name = Path.GetFileName(e.ResultFilePath);
            await Task.Yield();
            ReturnToEditor();
            Program.Report(new { saveId = ++saveId, savePath = AvailableName(dir, name) });
            var path = await choice.Task.WaitAsync(TimeSpan.FromSeconds(125));
            if (string.IsNullOrWhiteSpace(path)) { e.Cancel = true; return; }
            if (!Path.IsPathFullyQualified(path) || !Directory.Exists(Path.GetDirectoryName(path))
                || Directory.Exists(path) || path.AsSpan(2).Contains(':'))
                throw new IOException("下载路径无效");
            e.ResultFilePath = path;
            var download = e.DownloadOperation;
            var id = Guid.NewGuid().ToString("N");
            void Report(string status, bool initial = false, bool finished = false) =>
                Program.Report(new { transfer = new { id, path, status, initial, finished } });
            Report("准备下载", initial: true);
            var clock = Stopwatch.StartNew();
            void Progress(object? _, object args)
            {
                if (clock.ElapsedMilliseconds < 2000) return;
                clock.Restart();
                var total = download.TotalBytesToReceive;
                var done = download.BytesReceived;
                var amount = total > 0 ? $"{100.0 * done / total:F0}%" : $"{done / 1024} KiB";
                Report(amount);
            }
            void State(object? _, object args)
            {
                if (download.State == CoreWebView2DownloadState.InProgress) return;
                download.BytesReceivedChanged -= Progress;
                download.StateChanged -= State;
                if (download.State == CoreWebView2DownloadState.Completed)
                    Report("已完成", finished: true);
                else Report("已中断 · " + download.InterruptReason, finished: true);
            }
            download.BytesReceivedChanged += Progress;
            download.StateChanged += State;
        }
        catch (Exception ex) { e.Cancel = true; Program.Report(new { warning = ex.Message }); }
        finally { pendingSave = null; deferral.Complete(); }
    }
}
