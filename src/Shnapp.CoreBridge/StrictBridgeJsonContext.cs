using System.Text.Json;
using System.Text.Json.Serialization;
using Shnapp.Core;

namespace Shnapp.CoreBridge;

/// <summary>
/// Settings and video JSON. Unknown members are rejected, matching the Core's own video and settings contexts.
/// </summary>
[JsonSourceGenerationOptions(
    PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase,
    UseStringEnumConverter = true,
    UnmappedMemberHandling = JsonUnmappedMemberHandling.Disallow)]
[JsonSerializable(typeof(ShnappSettings))]
[JsonSerializable(typeof(VideoProject))]
[JsonSerializable(typeof(VideoProjectSummary[]))]
[JsonSerializable(typeof(VideoAsset))]
[JsonSerializable(typeof(VideoCreateRequest))]
[JsonSerializable(typeof(VideoImportRequest))]
[JsonSerializable(typeof(VideoAssetRequest))]
[JsonSerializable(typeof(string))]
internal sealed partial class StrictBridgeJsonContext : JsonSerializerContext;
