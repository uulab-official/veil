using System.Net;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Text;
using Veil.Agent;

namespace VeilAgent.Tests;

public class WebSocketRequestLimitTests
{
    [Fact]
    public async Task ReadsARequestWithinTheLimit()
    {
        var (server, client, disposables) = await ConnectedPairAsync();
        using var _ = disposables;

        await client.SendAsync(Encoding.UTF8.GetBytes("{\"type\":\"health.request\"}"), WebSocketMessageType.Text, true, default);
        var text = await WebSocketAgentServer.ReceiveTextAsync(server, default, maximumBytes: 64);

        Assert.Equal("{\"type\":\"health.request\"}", text);
    }

    [Fact]
    public async Task ClosesAConnectionWhoseRequestPassesTheLimit()
    {
        var (server, client, disposables) = await ConnectedPairAsync();
        using var _ = disposables;

        // Sent in pieces, as a large request arrives, so the limit holds before the end of the message.
        var piece = new byte[40];
        Array.Fill(piece, (byte)'a');
        await client.SendAsync(piece, WebSocketMessageType.Text, false, default);
        await client.SendAsync(piece, WebSocketMessageType.Text, false, default);
        var text = await WebSocketAgentServer.ReceiveTextAsync(server, default, maximumBytes: 64);

        Assert.Null(text);
        var buffer = new byte[16];
        var closing = await client.ReceiveAsync(buffer, default);
        Assert.Equal(WebSocketMessageType.Close, closing.MessageType);
        Assert.Equal(WebSocketCloseStatus.MessageTooBig, client.CloseStatus);
    }

    private static async Task<(WebSocket Server, WebSocket Client, CompositeDisposable Disposables)> ConnectedPairAsync()
    {
        var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        var port = ((IPEndPoint)listener.LocalEndpoint).Port;
        var clientTcp = new TcpClient();
        var accept = listener.AcceptTcpClientAsync();
        await clientTcp.ConnectAsync(IPAddress.Loopback, port);
        var serverTcp = await accept;
        listener.Stop();

        var server = WebSocket.CreateFromStream(serverTcp.GetStream(), isServer: true, subProtocol: null, keepAliveInterval: TimeSpan.Zero);
        var client = WebSocket.CreateFromStream(clientTcp.GetStream(), isServer: false, subProtocol: null, keepAliveInterval: TimeSpan.Zero);
        return (server, client, new CompositeDisposable(server, client, serverTcp, clientTcp));
    }

    private sealed class CompositeDisposable(params IDisposable[] items) : IDisposable
    {
        public void Dispose()
        {
            foreach (var item in items)
            {
                item.Dispose();
            }
        }
    }
}
