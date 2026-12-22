using System.Runtime.InteropServices;
using System.Text.Json;
using Shnapp.Core;

namespace Shnapp.CoreBridge;

/// <summary>
/// C entry points for the macOS app. Every response is UTF-8 JSON shaped as
/// <c>{"ok":true,"value":...}</c> or <c>{"ok":false,"error":"..."}</c>.
/// Callers release each returned string with <c>shnapp_string_free</c>.
/// </summary>
public static unsafe partial class Exports
{
    [UnmanagedCallersOnly(EntryPoint = "shnapp_list_summaries")]
    public static byte* ListSummaries(byte* rootPath) =>
        Respond(() =>
        {
            IReadOnlyList<ShnappSummary> summaries = new ShnappLibrary(ReadUtf8(rootPath))
                .ListSummariesAsync().GetAwaiter().GetResult();
            return JsonSerializer.Serialize(summaries.ToArray(), BridgeJsonContext.Default.ShnappSummaryArray);
        });

    [UnmanagedCallersOnly(EntryPoint = "shnapp_open_document")]
    public static byte* OpenDocument(byte* rootPath, byte* id) =>
        Respond(() =>
        {
            ShnappDocument? document = new ShnappLibrary(ReadUtf8(rootPath))
                .OpenAsync(Guid.Parse(ReadUtf8(id))).GetAwaiter().GetResult();
            return document is null
                ? "null"
                : JsonSerializer.Serialize(document, BridgeJsonContext.Default.ShnappDocument);
        });

    [UnmanagedCallersOnly(EntryPoint = "shnapp_string_free")]
    public static void FreeString(byte* value) => Marshal.FreeCoTaskMem((nint)value);

    [UnmanagedCallersOnly(EntryPoint = "shnapp_save_document")]
    public static byte* SaveDocument(byte* rootPath, byte* documentJson) =>
        Respond(() =>
        {
            ShnappDocument document = JsonSerializer.Deserialize(ReadUtf8(documentJson),
                BridgeJsonContext.Default.ShnappDocument) ?? throw new ArgumentException("The document is null.");
            new ShnappLibrary(ReadUtf8(rootPath)).SaveAsync(document).GetAwaiter().GetResult();
            return "null";
        });

    [UnmanagedCallersOnly(EntryPoint = "shnapp_delete_document")]
    public static byte* DeleteDocument(byte* rootPath, byte* id) =>
        Respond(() =>
        {
            new ShnappLibrary(ReadUtf8(rootPath)).DeleteAsync(Guid.Parse(ReadUtf8(id))).GetAwaiter().GetResult();
            return "null";
        });

    [UnmanagedCallersOnly(EntryPoint = "shnapp_document_directory")]
    public static byte* DocumentDirectory(byte* rootPath, byte* id) =>
        Respond(() => JsonSerializer.Serialize(
            new ShnappLibrary(ReadUtf8(rootPath)).GetDocumentDirectory(Guid.Parse(ReadUtf8(id))),
            BridgeJsonContext.Default.String));

    private static string ReadUtf8(byte* value) =>
        Marshal.PtrToStringUTF8((nint)value) ?? throw new ArgumentNullException(nameof(value));

    private static T ReadJson<T>(byte* value, System.Text.Json.Serialization.Metadata.JsonTypeInfo<T> typeInfo) =>
        JsonSerializer.Deserialize(ReadUtf8(value), typeInfo) ?? throw new ArgumentException("The JSON value is null.");

    private static byte* Respond(Func<string> produce)
    {
        string envelope;
        try
        {
            envelope = "{\"ok\":true,\"value\":" + produce() + "}";
        }
        catch (Exception exception)
        {
            envelope = "{\"ok\":false,\"error\":\"" + JsonEncodedText.Encode(exception.Message) + "\"}";
        }

        return (byte*)Marshal.StringToCoTaskMemUTF8(envelope);
    }
}
