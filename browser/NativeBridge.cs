using System.Buffers.Binary;
using System.IO.Pipes;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Threading.Channels;

// Chrome starts a short-lived second instance of this executable. The random
// launch id pairs that instance with just one local, same-user ChromeCast.
sealed class NativeBridge : IDisposable
{
    public const string Origin = "chrome-extension://nbhmadoijmgmlpbhjakjcpfickjfggii/";
    const string Prefix = "htmlview-nvim-";
    const int Limit = 128 * 1024;
    readonly NamedPipeServerStream pipe;
    readonly Channel<byte[]> queue = Channel.CreateBounded<byte[]>(128);
    readonly CancellationTokenSource stop = new();
    readonly Action focus;
    bool connected, disposed;

    static async Task<JsonElement> Read(Stream stream, CancellationToken token)
    {
        byte[] head = new byte[4];
        await stream.ReadExactlyAsync(head, token);
        int length = BinaryPrimitives.ReadInt32LittleEndian(head);
        if (length <= 0 || length > Limit) throw new InvalidDataException("Invalid frame");
        var data = new byte[length];
        await stream.ReadExactlyAsync(data, token);
        return JsonSerializer.Deserialize<JsonElement>(data);
    }

    static async Task Write(Stream stream, byte[] data, CancellationToken token)
    {
        if (data.Length > Limit) throw new InvalidDataException("Oversized HTMLView command");
        var head = new byte[4];
        BinaryPrimitives.WriteInt32LittleEndian(head, data.Length);
        await stream.WriteAsync(head, token);
        await stream.WriteAsync(data, token);
        await stream.FlushAsync(token);
    }

    public static async Task<int> RunHost()
    {
        try
        {
            using var input = Console.OpenStandardInput();
            using var output = Console.OpenStandardOutput();
            var hello = await Read(input, CancellationToken.None);
            if (!hello.TryGetProperty("bind", out var bind) || bind.GetString() is not string id ||
                !Regex.IsMatch(id, @"\A[0-9a-f]{32}\z")) return 2;
            using var pipe = new NamedPipeClientStream(".", Prefix + id, PipeDirection.InOut,
                PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
            await pipe.ConnectAsync(2500);
            // Both sides use the same four-byte little-endian JSON framing.
            var up = Task.Run(() => input.CopyToAsync(pipe));
            var down = Task.Run(() => pipe.CopyToAsync(output));
            await await Task.WhenAny(up, down);
            return 0;
        }
        catch (Exception) { return 1; } // stdout is reserved for framed data
    }

    public NativeBridge(string id, Action focus)
    {
        this.focus = focus;
        pipe = new NamedPipeServerStream(Prefix + id, PipeDirection.InOut, 1,
            PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
        _ = Run(stop.Token);
    }

    async Task Run(CancellationToken token)
    {
        try
        {
            await pipe.WaitForConnectionAsync(token);
            await Write(pipe, JsonSerializer.SerializeToUtf8Bytes(new { bound = true }), token);
            var reader = Receive(token);
            var writer = Send(token);
            await await Task.WhenAny(reader, writer);
        }
        catch (Exception ex) when (ex is IOException or JsonException or OperationCanceledException
            or InvalidOperationException or InvalidDataException) { }
        finally
        {
            if (!disposed)
            {
                if (connected) Program.Report(new { extension = false });
                Dispose();
            }
        }
    }

    async Task Send(CancellationToken token)
    {
        await foreach (var data in queue.Reader.ReadAllAsync(token)) await Write(pipe, data, token);
    }

    async Task Receive(CancellationToken token)
    {
        while (!token.IsCancellationRequested)
        {
            var msg = await Read(pipe, token);
            if (disposed || msg.ValueKind != JsonValueKind.Object) return;
            if (msg.TryGetProperty("location", out var location) && location.ValueKind == JsonValueKind.String)
            {
                string? url = location.GetString();
                connected = url?.Length <= 16384 && Uri.TryCreate(url, UriKind.Absolute, out var uri)
                    && uri.Scheme is "http" or "https" && uri.UserInfo.Length == 0;
                if (connected) Program.Report(new { extension = true, url, hints = 0, matches = 0, match = 0 });
                else Program.Report(new { extension = false });
                continue;
            }
            if (!connected || !msg.TryGetProperty("request", out var rid) || !rid.TryGetInt32(out int request)) continue;
            var result = new Dictionary<string, object?> { ["response"] = request };
            foreach (string name in new[] { "scrollX", "scrollY", "hints", "mediaTime", "match", "matches" })
                if (msg.TryGetProperty(name, out var x) && x.ValueKind == JsonValueKind.Number &&
                    x.TryGetDouble(out double number) && double.IsFinite(number)) result[name] = number;
            foreach (string name in new[] { "muted", "paused", "editing" })
                if (msg.TryGetProperty(name, out var x) && x.ValueKind is JsonValueKind.True or JsonValueKind.False)
                    result[name] = x.GetBoolean();
            if (msg.TryGetProperty("failed", out var failed) && failed.ValueKind == JsonValueKind.True)
            {
                result["warning"] = "Chrome 无法操作此页面，请检查扩展的网站权限或切换到网页交互模式";
                result["hints"] = 0;
            }
            if (msg.TryGetProperty("missing", out var missing) && missing.ValueKind == JsonValueKind.True)
                result["warning"] = "当前页面没有匹配的可见元素";
            if (result.TryGetValue("editing", out var edit) && edit is true) focus();
            Program.Report(result);
        }
    }

    public bool TrySend(Command cmd)
    {
        if (!connected || disposed || cmd.Action is not ("hints" or "pick" or "prefix" or "cancel"
            or "find" or "next" or "previous" or "clear" or "scroll" or "input" or "media"
            or "back" or "forward" or "reload")) return false;
        var data = JsonSerializer.SerializeToUtf8Bytes(new { action = cmd.Action, value = cmd.Value, request = cmd.Request });
        if (data.Length > Limit || !queue.Writer.TryWrite(data)) Program.Report(new { warning = "Chrome 消息队列已满" });
        return true;
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        connected = false;
        queue.Writer.TryComplete();
        stop.Cancel();
        pipe.Dispose();
        stop.Dispose();
    }
}
