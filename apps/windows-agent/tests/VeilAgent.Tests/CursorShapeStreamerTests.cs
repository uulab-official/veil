using System.Text.Json.Nodes;
using Veil.Agent;
using Xunit;

public class CursorShapeStreamerTests
{
    [Fact]
    public void ClassifiesSharedSystemCursorsAndCallsTheRestOther()
    {
        var map = SystemCursors.Build(id => id == 32513 ? 0x1001 : id == 32649 ? 0x1002 : 0);

        Assert.Equal("ibeam", SystemCursors.Classify(0x1001, map));
        Assert.Equal("hand", SystemCursors.Classify(0x1002, map));
        Assert.Equal("other", SystemCursors.Classify(0x9999, map));
    }

    [Fact]
    public void EveryShapeASystemCursorMapsToIsOneTheProtocolNames()
    {
        foreach (var shape in SystemCursors.ShapesByResourceId.Values)
        {
            Assert.Contains(shape, CursorShapeStreamer.Shapes);
        }
        Assert.Contains("other", CursorShapeStreamer.Shapes);
    }

    [Fact]
    public async Task SendsOnlyWhenTheShapeChangesAndRemembersTheLastOne()
    {
        var samples = new Queue<nint?>([1, 1, 2, null, 0, 2, 1]);
        var sent = new List<string>();
        using var cancellation = new CancellationTokenSource();
        var streamer = new CursorShapeStreamer(
            readCursor: () => samples.Count > 0 ? samples.Dequeue() : null,
            classify: handle => handle == 1 ? "arrow" : "ibeam",
            delay: (_, token) =>
            {
                if (samples.Count == 0)
                {
                    cancellation.Cancel();
                }
                token.ThrowIfCancellationRequested();
                return Task.CompletedTask;
            });

        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => streamer.StreamAsync(
            (message, _) =>
            {
                sent.Add(message["shape"]!.GetValue<string>());
                return Task.CompletedTask;
            },
            cancellation.Token));

        Assert.Equal(["arrow", "ibeam", "arrow"], sent);
        Assert.Equal("arrow", streamer.CurrentEvent()!["shape"]!.GetValue<string>());
        Assert.Equal("cursor.shape", streamer.CurrentEvent()!["type"]!.GetValue<string>());
    }

    [Fact]
    public void MatchesTheProtocolFixture()
    {
        var fixture = JsonNode.Parse(File.ReadAllText(ProtocolFixturePath("cursor.shape.json")))!.AsObject();
        var made = CursorShapeStreamer.Event(fixture["shape"]!.GetValue<string>());
        Assert.True(JsonNode.DeepEquals(fixture, made));
    }

    private static string ProtocolFixturePath(string name)
    {
        var directory = new DirectoryInfo(AppContext.BaseDirectory);
        while (directory is not null && !Directory.Exists(Path.Combine(directory.FullName, "harness", "protocol-fixtures")))
        {
            directory = directory.Parent;
        }
        return Path.Combine(directory!.FullName, "harness", "protocol-fixtures", name);
    }
}
