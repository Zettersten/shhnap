using System.Runtime.InteropServices;
using System.Text.Json;
using Shnapp.Core;

namespace Shnapp.CoreBridge;

public static unsafe partial class Exports
{
    [UnmanagedCallersOnly(EntryPoint = "shnapp_load_settings")]
    public static byte* LoadSettings(byte* rootPath) =>
        Respond(() =>
        {
            ShnappSettings settings = new ShnappLibrary(ReadUtf8(rootPath)).LoadSettingsAsync()
                .GetAwaiter().GetResult();
            return JsonSerializer.Serialize(settings, StrictBridgeJsonContext.Default.ShnappSettings);
        });

    [UnmanagedCallersOnly(EntryPoint = "shnapp_save_settings")]
    public static byte* SaveSettings(byte* rootPath, byte* settingsJson) =>
        Respond(() =>
        {
            ShnappSettings settings = ReadJson(settingsJson, StrictBridgeJsonContext.Default.ShnappSettings);
            new ShnappLibrary(ReadUtf8(rootPath)).SaveSettingsAsync(settings).GetAwaiter().GetResult();
            return "null";
        });
}
