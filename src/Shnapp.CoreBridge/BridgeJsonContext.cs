using System.Text.Json.Serialization;
using Shnapp.Core;

namespace Shnapp.CoreBridge;

[JsonSourceGenerationOptions(
    PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase,
    UseStringEnumConverter = true)]
[JsonSerializable(typeof(ShnappDocument))]
[JsonSerializable(typeof(ShnappSummary[]))]
[JsonSerializable(typeof(string))]
internal sealed partial class BridgeJsonContext : JsonSerializerContext;
