using System.Net;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Text;

namespace Veil.Agent.Tests;

public sealed class AgentChallengeTests
{
    private const string Token = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
    private const string HostNonce = "1111111111111111111111111111111111111111111111111111111111111111";
    private const string AgentNonce = "2222222222222222222222222222222222222222222222222222222222222222";
    private static readonly byte[] Key = Enumerable.Range(0, 32).Select(value => (byte)value).ToArray();

    // The host's tests check the same values (GuestAgentChallengeTests), and docs/protocol.md lists them.
    private const string AgentProof = "c12f6683c088fd2a4bfbbce348d77ae6c280a2f65c423c78cab8e3da84ea31a2";
    private const string HostProof = "056ee85a49da1caa1b5db05796e1c5330c01f7b75b1369a72b54cda663dc43c7";

    [Fact]
    public void ProofsMatchTheSharedVector()
    {
        Assert.Equal(AgentProof, AgentChallenge.AgentProof(Key, HostNonce, AgentNonce));
        Assert.Equal(HostProof, AgentChallenge.HostProof(Key, HostNonce, AgentNonce));
        // Hex digits compare the same in either case.
        Assert.Equal(AgentProof, AgentChallenge.AgentProof(Key, HostNonce.ToUpperInvariant(), AgentNonce));
    }

    [Fact]
    public void FindsTheKeyAmongOemStrings()
    {
        var hex = Convert.ToHexString(Key).ToLowerInvariant();
        var strings = new[] { AgentAccessToken.OemStringPrefix + Token, AgentChallenge.OemStringPrefix + hex };

        Assert.Equal(Key, AgentChallenge.KeyFromOemStrings(strings));
        Assert.Equal(Token, AgentAccessToken.FromOemStrings(strings));
        Assert.Null(AgentChallenge.KeyFromOemStrings([AgentAccessToken.OemStringPrefix + Token]));
        // Another length, or not hex: not a key Veil wrote.
        Assert.Null(AgentChallenge.KeyFromOemStrings([AgentChallenge.OemStringPrefix + hex[..^2]]));
        Assert.Null(AgentChallenge.KeyFromOemStrings([AgentChallenge.OemStringPrefix + new string('z', 64)]));
    }

    [Fact]
    public void ReadsTheHostNonceOnlyFromAChallengeHandshake()
    {
        var headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        Assert.Null(AgentChallenge.HostNonce(headers));

        headers[AgentChallenge.HostNonceHeaderName] = HostNonce;
        Assert.Null(AgentChallenge.HostNonce(headers));

        headers[AgentChallenge.AuthHeaderName] = "challenge-v2";
        Assert.Null(AgentChallenge.HostNonce(headers));

        headers[AgentChallenge.AuthHeaderName] = AgentChallenge.Scheme;
        Assert.Equal(HostNonce, AgentChallenge.HostNonce(headers));

        headers[AgentChallenge.HostNonceHeaderName] = HostNonce[..^1];
        Assert.Null(AgentChallenge.HostNonce(headers));
    }

    [Fact]
    public void TakesOnlyAnAuthProofWithTheHostProof()
    {
        var fixture = File.ReadAllText(RepositoryFile("harness/protocol-fixtures/auth.proof.json"));
        Assert.True(AgentChallenge.IsHostProofMessage(fixture, Key, HostNonce, AgentNonce));

        // The agent's own proof, a proof for other nonces, another type, and text that is not JSON.
        Assert.False(AgentChallenge.IsHostProofMessage(ProofMessage(AgentProof), Key, HostNonce, AgentNonce));
        Assert.False(AgentChallenge.IsHostProofMessage(fixture, Key, AgentNonce, HostNonce));
        Assert.False(AgentChallenge.IsHostProofMessage(
            $"{{\"type\":\"agent.health.request\",\"proof\":\"{HostProof}\"}}", Key, HostNonce, AgentNonce));
        Assert.False(AgentChallenge.IsHostProofMessage("{\"type\":\"auth.proof\"}", Key, HostNonce, AgentNonce));
        Assert.False(AgentChallenge.IsHostProofMessage("auth.proof", Key, HostNonce, AgentNonce));
    }

    [Fact]
    public async Task AMachineWithAKeyCompletesTheChallengeHandshake()
    {
        await using var pair = await HandshakePair.StartAsync(Token, Key);

        var response = await pair.UpgradeAsync(
            (AgentChallenge.AuthHeaderName, AgentChallenge.Scheme),
            (AgentChallenge.HostNonceHeaderName, HostNonce));

        Assert.Equal(101, response.Status);
        Assert.Equal(AgentChallenge.Scheme, response.Headers[AgentChallenge.AuthHeaderName]);
        var agentNonce = response.Headers[AgentChallenge.AgentNonceHeaderName];
        Assert.True(AgentChallenge.IsNonce(agentNonce));
        Assert.Equal(
            AgentChallenge.AgentProof(Key, HostNonce, agentNonce),
            response.Headers[AgentChallenge.AgentProofHeaderName]);

        using var client = pair.ClientSocket();
        // Nothing is accepted until the proof arrives.
        Assert.False(pair.Accepted.IsCompleted);
        await SendTextAsync(client, ProofMessage(AgentChallenge.HostProof(Key, HostNonce, agentNonce)));

        var accepted = await pair.Accepted.WaitAsync(TimeSpan.FromSeconds(5));
        Assert.NotNull(accepted);
        using var server = accepted!.Socket;
        // The proof was taken by the handshake: the first request is the next message.
        await SendTextAsync(client, "{\"type\":\"agent.health.request\"}");
        Assert.Equal("{\"type\":\"agent.health.request\"}", await WebSocketAgentServer.ReceiveTextAsync(server, default));
    }

    [Fact]
    public async Task AMachineWithAKeyRefusesTheTokenAlone()
    {
        await using var pair = await HandshakePair.StartAsync(Token, Key);

        var response = await pair.UpgradeAsync((AgentAccessToken.HeaderName, Token));

        Assert.Equal(401, response.Status);
        Assert.Null(await pair.Accepted.WaitAsync(TimeSpan.FromSeconds(5)));
    }

    [Fact]
    public async Task AMachineWithAKeyClosesAConnectionWithAWrongProof()
    {
        await using var pair = await HandshakePair.StartAsync(Token, Key);
        var response = await pair.UpgradeAsync(
            (AgentChallenge.AuthHeaderName, AgentChallenge.Scheme),
            (AgentChallenge.HostNonceHeaderName, HostNonce));
        Assert.Equal(101, response.Status);

        using var client = pair.ClientSocket();
        // A proof for a nonce the agent did not send, as a recorded one would be.
        await SendTextAsync(client, ProofMessage(HostProof));

        Assert.Null(await pair.Accepted.WaitAsync(TimeSpan.FromSeconds(5)));
        var closing = await client.ReceiveAsync(new byte[64], default).WaitAsync(TimeSpan.FromSeconds(5));
        Assert.Equal(WebSocketMessageType.Close, closing.MessageType);
        Assert.Equal(WebSocketCloseStatus.PolicyViolation, client.CloseStatus);
    }

    [Fact]
    public async Task AMachineWithAKeyClosesAConnectionThatSendsARequestFirst()
    {
        await using var pair = await HandshakePair.StartAsync(Token, Key);
        var response = await pair.UpgradeAsync(
            (AgentChallenge.AuthHeaderName, AgentChallenge.Scheme),
            (AgentChallenge.HostNonceHeaderName, HostNonce));
        Assert.Equal(101, response.Status);

        using var client = pair.ClientSocket();
        await SendTextAsync(client, "{\"type\":\"app.launch.request\",\"appId\":\"notepad\"}");

        Assert.Null(await pair.Accepted.WaitAsync(TimeSpan.FromSeconds(5)));
    }

    [Fact]
    public async Task GivesUpOnAHostThatNeverSendsItsProof()
    {
        var (server, client, disposables) = await ConnectedPairAsync();
        using var _ = disposables;

        var proved = await WebSocketAgentServer.ReceiveHostProofAsync(
            server, Key, HostNonce, AgentNonce, TimeSpan.FromMilliseconds(100), default);

        Assert.False(proved);
        Assert.Equal(WebSocketState.Aborted, server.State);
        Assert.Equal(WebSocketState.Open, client.State);
    }

    [Fact]
    public async Task RefusesAProofLargerThanAProofCanBe()
    {
        var (server, client, disposables) = await ConnectedPairAsync();
        using var _ = disposables;

        await SendTextAsync(client, new string('a', WebSocketAgentServer.MaximumHostProofBytes + 1));
        var proved = await WebSocketAgentServer.ReceiveHostProofAsync(
            server, Key, HostNonce, AgentNonce, TimeSpan.FromSeconds(5), default);

        Assert.False(proved);
    }

    [Fact]
    public async Task AMachineWithOnlyATokenKeepsTheTokenHandshake()
    {
        await using (var pair = await HandshakePair.StartAsync(Token, key: null))
        {
            var response = await pair.UpgradeAsync((AgentAccessToken.HeaderName, Token));
            Assert.Equal(101, response.Status);
            Assert.False(response.Headers.ContainsKey(AgentChallenge.AuthHeaderName));
            Assert.NotNull(await pair.Accepted.WaitAsync(TimeSpan.FromSeconds(5)));
        }

        // A host that asks for the challenge learns from the refusal that this machine has no key.
        await using (var pair = await HandshakePair.StartAsync(Token, key: null))
        {
            var response = await pair.UpgradeAsync(
                (AgentChallenge.AuthHeaderName, AgentChallenge.Scheme),
                (AgentChallenge.HostNonceHeaderName, HostNonce));
            Assert.Equal(401, response.Status);
        }
    }

    [Fact]
    public async Task AMachineWithoutSecretsAcceptsWithoutAChallenge()
    {
        await using var pair = await HandshakePair.StartAsync(token: null, key: null);

        var response = await pair.UpgradeAsync(
            (AgentChallenge.AuthHeaderName, AgentChallenge.Scheme),
            (AgentChallenge.HostNonceHeaderName, HostNonce));

        Assert.Equal(101, response.Status);
        Assert.False(response.Headers.ContainsKey(AgentChallenge.AuthHeaderName));
        Assert.NotNull(await pair.Accepted.WaitAsync(TimeSpan.FromSeconds(5)));
    }

    private static string ProofMessage(string proof) =>
        $"{{\"type\":\"auth.proof\",\"protocolVersion\":1,\"proof\":\"{proof}\"}}";

    private static Task SendTextAsync(WebSocket socket, string text) =>
        socket.SendAsync(Encoding.UTF8.GetBytes(text), WebSocketMessageType.Text, true, default);

    private static string RepositoryFile(string relativePath)
    {
        var directory = new DirectoryInfo(AppContext.BaseDirectory);
        while (directory is not null && !Directory.Exists(Path.Combine(directory.FullName, "harness")))
        {
            directory = directory.Parent;
        }
        Assert.NotNull(directory);
        return Path.Combine(directory!.FullName, relativePath);
    }

    private static async Task<(WebSocket Server, WebSocket Client, IDisposable Disposables)> ConnectedPairAsync()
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
        return (server, client, new Disposables(server, client, serverTcp, clientTcp));
    }

    private sealed class Disposables(params IDisposable[] items) : IDisposable
    {
        public void Dispose()
        {
            foreach (var item in items)
            {
                item.Dispose();
            }
        }
    }

    private sealed record UpgradeResponse(int Status, Dictionary<string, string> Headers);

    /// <summary>The agent's handshake on one end of a loopback connection, and a raw client on the other.</summary>
    private sealed class HandshakePair : IAsyncDisposable
    {
        private readonly TcpClient serverTcp;
        private readonly TcpClient clientTcp;

        public Task<WebSocketAgentServer.AcceptedWebSocket?> Accepted { get; }

        private HandshakePair(TcpClient serverTcp, TcpClient clientTcp, string? token, byte[]? key)
        {
            this.serverTcp = serverTcp;
            this.clientTcp = clientTcp;
            Accepted = WebSocketAgentServer.AcceptWebSocketAsync(serverTcp.GetStream(), token, key, default);
        }

        public static async Task<HandshakePair> StartAsync(string? token, byte[]? key)
        {
            var listener = new TcpListener(IPAddress.Loopback, 0);
            listener.Start();
            var port = ((IPEndPoint)listener.LocalEndpoint).Port;
            var clientTcp = new TcpClient();
            var accept = listener.AcceptTcpClientAsync();
            await clientTcp.ConnectAsync(IPAddress.Loopback, port);
            var serverTcp = await accept;
            listener.Stop();
            return new HandshakePair(serverTcp, clientTcp, token, key);
        }

        public async Task<UpgradeResponse> UpgradeAsync(params (string Name, string Value)[] headers)
        {
            var request = new StringBuilder(
                "GET / HTTP/1.1\r\n" +
                "Host: 127.0.0.1\r\n" +
                "Connection: Upgrade\r\n" +
                "Upgrade: websocket\r\n" +
                "Sec-WebSocket-Version: 13\r\n" +
                "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n");
            foreach (var (name, value) in headers)
            {
                request.Append(name).Append(": ").Append(value).Append("\r\n");
            }
            request.Append("\r\n");
            var stream = clientTcp.GetStream();
            await stream.WriteAsync(Encoding.ASCII.GetBytes(request.ToString()));

            // One byte at a time, so nothing after the header block is taken from the WebSocket.
            var received = new List<byte>();
            var one = new byte[1];
            while (!EndsWithBlankLine(received))
            {
                var count = await stream.ReadAsync(one).AsTask().WaitAsync(TimeSpan.FromSeconds(5));
                if (count == 0)
                {
                    break;
                }
                received.Add(one[0]);
            }

            var lines = Encoding.ASCII.GetString(received.ToArray()).Split("\r\n", StringSplitOptions.RemoveEmptyEntries);
            var status = int.Parse(lines[0].Split(' ')[1]);
            var parsed = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            foreach (var line in lines.Skip(1))
            {
                var separator = line.IndexOf(':');
                if (separator > 0)
                {
                    parsed[line[..separator].Trim()] = line[(separator + 1)..].Trim();
                }
            }
            return new UpgradeResponse(status, parsed);
        }

        public WebSocket ClientSocket() =>
            WebSocket.CreateFromStream(clientTcp.GetStream(), isServer: false, subProtocol: null, keepAliveInterval: TimeSpan.Zero);

        public async ValueTask DisposeAsync()
        {
            clientTcp.Dispose();
            try
            {
                (await Accepted.WaitAsync(TimeSpan.FromSeconds(5)))?.Socket.Dispose();
            }
            catch (Exception error) when (error is IOException or WebSocketException or TimeoutException or OperationCanceledException)
            {
                // The handshake was still reading when the client went away.
            }
            serverTcp.Dispose();
        }

        private static bool EndsWithBlankLine(List<byte> bytes) =>
            bytes.Count >= 4
            && bytes[^4] == '\r' && bytes[^3] == '\n' && bytes[^2] == '\r' && bytes[^1] == '\n';
    }
}
