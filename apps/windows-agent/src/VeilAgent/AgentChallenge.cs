using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace Veil.Agent;

/// <summary>
/// The handshake in which the host and the agent each prove they hold the machine's agent key, without
/// either sending it.
/// </summary>
/// <remarks>
/// <see cref="AgentAccessToken"/> is a secret the host sends, so whatever answers on the forwarded port
/// learns it: another account on the Mac that takes the port while Windows is off or suspended. The key
/// never crosses the connection. Veil puts it in a second SMBIOS OEM string,
/// <c>org.uulab.veil.agent-key=</c>, new for every cold boot.
///
/// The host asks with <c>X-Veil-Agent-Auth: challenge-v1</c> and a nonce in <c>X-Veil-Host-Nonce</c>. The
/// agent answers the upgrade with its own nonce and <c>X-Veil-Agent-Proof</c>, an HMAC-SHA256 under the key
/// over both nonces, which shows the host it reached this machine. The host's first message is
/// <c>auth.proof</c> with its HMAC over the same nonces under another label, and the agent reads nothing
/// else until that arrives. Each proof covers the other side's fresh nonce, so a recorded one is useless.
///
/// A machine that carries the key accepts no other handshake: an agent that also took the token would let
/// whoever learned the token in.
/// </remarks>
public static class AgentChallenge
{
    public const string AuthHeaderName = "X-Veil-Agent-Auth";
    public const string Scheme = "challenge-v1";
    public const string HostNonceHeaderName = "X-Veil-Host-Nonce";
    public const string AgentNonceHeaderName = "X-Veil-Agent-Nonce";
    public const string AgentProofHeaderName = "X-Veil-Agent-Proof";
    public const string OemStringPrefix = "org.uulab.veil.agent-key=";

    private const string ProofContext = "veil-agent-auth-v1";
    private const int KeyByteCount = 32;
    private const int NonceByteCount = 32;

    /// <summary>The key among SMBIOS OEM strings, or null: 64 hex digits after the prefix.</summary>
    public static byte[]? KeyFromOemStrings(IEnumerable<string> strings)
    {
        foreach (var value in strings)
        {
            if (!value.StartsWith(OemStringPrefix, StringComparison.Ordinal))
            {
                continue;
            }
            var hex = value[OemStringPrefix.Length..].Trim();
            if (hex.Length == KeyByteCount * 2 && hex.All(char.IsAsciiHexDigit))
            {
                return Convert.FromHexString(hex);
            }
        }
        return null;
    }

    /// <summary>A nonce as both sides write it: 64 hex digits.</summary>
    public static bool IsNonce(string? value) =>
        value is not null && value.Length == NonceByteCount * 2 && value.All(char.IsAsciiHexDigit);

    public static string NewNonce() =>
        Convert.ToHexString(RandomNumberGenerator.GetBytes(NonceByteCount)).ToLowerInvariant();

    /// <summary>
    /// The host's nonce, when the handshake asks for the challenge and carries a well-formed one.
    /// </summary>
    public static string? HostNonce(IReadOnlyDictionary<string, string> headers)
    {
        if (!headers.TryGetValue(AuthHeaderName, out var scheme)
            || !string.Equals(scheme.Trim(), Scheme, StringComparison.OrdinalIgnoreCase)
            || !headers.TryGetValue(HostNonceHeaderName, out var nonce))
        {
            return null;
        }
        nonce = nonce.Trim();
        return IsNonce(nonce) ? nonce.ToLowerInvariant() : null;
    }

    /// <summary>What the agent sends in <c>X-Veil-Agent-Proof</c>.</summary>
    public static string AgentProof(byte[] key, string hostNonce, string agentNonce) =>
        Proof(key, "agent", hostNonce, agentNonce);

    /// <summary>What the host sends in <c>auth.proof</c>.</summary>
    public static string HostProof(byte[] key, string hostNonce, string agentNonce) =>
        Proof(key, "host", hostNonce, agentNonce);

    /// <summary>
    /// Whether <paramref name="message"/> is an <c>auth.proof</c> carrying the host's proof for these nonces.
    /// </summary>
    public static bool IsHostProofMessage(string message, byte[] key, string hostNonce, string agentNonce)
    {
        string? presented;
        try
        {
            using var document = JsonDocument.Parse(message);
            var root = document.RootElement;
            if (root.ValueKind != JsonValueKind.Object
                || !root.TryGetProperty("type", out var type)
                || type.ValueKind != JsonValueKind.String
                || type.GetString() != MessageTypes.AuthProof
                || !root.TryGetProperty("proof", out var proof)
                || proof.ValueKind != JsonValueKind.String)
            {
                return false;
            }
            presented = proof.GetString();
        }
        catch (JsonException)
        {
            return false;
        }

        if (!IsNonce(presented))
        {
            return false;
        }
        return CryptographicOperations.FixedTimeEquals(
            Encoding.ASCII.GetBytes(presented!.ToLowerInvariant()),
            Encoding.ASCII.GetBytes(HostProof(key, hostNonce, agentNonce)));
    }

    private static string Proof(byte[] key, string role, string hostNonce, string agentNonce)
    {
        var text = $"{ProofContext}\n{role}\n{hostNonce.ToLowerInvariant()}\n{agentNonce.ToLowerInvariant()}";
        return Convert.ToHexString(HMACSHA256.HashData(key, Encoding.ASCII.GetBytes(text))).ToLowerInvariant();
    }
}
