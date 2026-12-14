using System.Text.Json.Nodes;
using Veil.Agent;

namespace VeilAgent.Tests;

/// <summary>
/// Checks the agent's generated message types against the fixtures in <c>harness/protocol-fixtures</c>, the
/// one set the host and the JavaScript harness check too.
/// </summary>
public class ProtocolCatalogTests
{
    private static string FixtureDirectory()
    {
        for (var directory = new DirectoryInfo(AppContext.BaseDirectory); directory is not null; directory = directory.Parent)
        {
            var candidate = Path.Combine(directory.FullName, "harness", "protocol-fixtures");
            if (Directory.Exists(candidate))
            {
                return candidate;
            }
        }
        throw new DirectoryNotFoundException("harness/protocol-fixtures was not found above the test output.");
    }

    [Fact]
    public void EveryFixtureTypeIsKnown()
    {
        var known = MessageTypes.All.ToHashSet(StringComparer.Ordinal);
        var fixtures = Directory.GetFiles(FixtureDirectory(), "*.json");
        Assert.NotEmpty(fixtures);

        foreach (var path in fixtures)
        {
            var type = JsonNode.Parse(File.ReadAllText(path))?["type"]?.GetValue<string>();
            Assert.True(type is not null && known.Contains(type), $"{Path.GetFileName(path)} has type {type}, which MessageTypes does not list.");
        }
    }

    [Fact]
    public void MessageTypesAreDistinct()
    {
        Assert.Equal(MessageTypes.All.Count, MessageTypes.All.Distinct(StringComparer.Ordinal).Count());
    }

    [Theory]
    [InlineData(ProtocolVersions.Minimum, true)]
    [InlineData(ProtocolVersions.Current + 1, true)]
    [InlineData(ProtocolVersions.Minimum - 1, false)]
    public void TurnsAwayOnlyHostsOlderThanTheMinimum(int hostVersion, bool accepted)
    {
        Assert.Equal(accepted, ProtocolVersions.AcceptsPeer(hostVersion));
    }
}
