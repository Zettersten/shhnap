using System.Runtime.InteropServices;
using System.Text.Json;
using Shnapp.Core;

namespace Shnapp.CoreBridge;

public static unsafe partial class Exports
{
    [UnmanagedCallersOnly(EntryPoint = "shnapp_list_video_projects")]
    public static byte* ListVideoProjects(byte* rootPath) =>
        Respond(() =>
        {
            VideoProjectSummary[] summaries = VideoStore(rootPath).ListAsync().GetAwaiter().GetResult().ToArray();
            return JsonSerializer.Serialize(summaries, StrictBridgeJsonContext.Default.VideoProjectSummaryArray);
        });

    [UnmanagedCallersOnly(EntryPoint = "shnapp_open_video_project")]
    public static byte* OpenVideoProject(byte* rootPath, byte* id) =>
        Respond(() =>
        {
            VideoProject project = VideoStore(rootPath).OpenAsync(Guid.Parse(ReadUtf8(id)))
                .GetAwaiter().GetResult();
            return JsonSerializer.Serialize(project, StrictBridgeJsonContext.Default.VideoProject);
        });

    [UnmanagedCallersOnly(EntryPoint = "shnapp_save_video_project")]
    public static byte* SaveVideoProject(byte* rootPath, byte* projectJson) =>
        Respond(() =>
        {
            VideoProject project = ReadJson(projectJson, StrictBridgeJsonContext.Default.VideoProject);
            VideoStore(rootPath).SaveAsync(project).GetAwaiter().GetResult();
            return "null";
        });

    [UnmanagedCallersOnly(EntryPoint = "shnapp_create_video_project")]
    public static byte* CreateVideoProject(byte* rootPath, byte* requestJson) =>
        Respond(() =>
        {
            VideoCreateRequest request = ReadJson(requestJson, StrictBridgeJsonContext.Default.VideoCreateRequest);
            VideoProject project = VideoProject.CreateRecording(request.Title, request.Duration,
                request.Width, request.Height, request.RecordingPath, request.ComputerAudioPath,
                request.MicrophoneAudioPath, request.Id, request.FrameRate);
            VideoStore(rootPath).SaveAsync(project).GetAwaiter().GetResult();
            return JsonSerializer.Serialize(project, StrictBridgeJsonContext.Default.VideoProject);
        });

    [UnmanagedCallersOnly(EntryPoint = "shnapp_prepare_video_project_directory")]
    public static byte* PrepareVideoProjectDirectory(byte* rootPath, byte* id) =>
        Respond(() => JsonSerializer.Serialize(
            VideoStore(rootPath).PrepareProjectDirectory(Guid.Parse(ReadUtf8(id))),
            StrictBridgeJsonContext.Default.String));

    [UnmanagedCallersOnly(EntryPoint = "shnapp_video_project_directory")]
    public static byte* VideoProjectDirectory(byte* rootPath, byte* id) =>
        Respond(() => JsonSerializer.Serialize(
            VideoStore(rootPath).GetProjectDirectory(Guid.Parse(ReadUtf8(id))),
            StrictBridgeJsonContext.Default.String));

    [UnmanagedCallersOnly(EntryPoint = "shnapp_import_video_asset")]
    public static byte* ImportVideoAsset(byte* rootPath, byte* requestJson) =>
        Respond(() =>
        {
            VideoImportRequest request = ReadJson(requestJson, StrictBridgeJsonContext.Default.VideoImportRequest);
            using var source = new FileStream(request.SourcePath, FileMode.Open, FileAccess.Read,
                FileShare.Read, 1024 * 1024, FileOptions.Asynchronous);
            VideoAsset asset = VideoStore(rootPath).ImportAssetAsync(request.Project, request.Kind,
                Path.GetExtension(request.SourcePath), source, request.Duration).GetAwaiter().GetResult();
            return JsonSerializer.Serialize(asset, StrictBridgeJsonContext.Default.VideoAsset);
        });

    [UnmanagedCallersOnly(EntryPoint = "shnapp_video_asset_path")]
    public static byte* VideoAssetPath(byte* rootPath, byte* requestJson) =>
        Respond(() =>
        {
            VideoAssetRequest request = ReadJson(requestJson, StrictBridgeJsonContext.Default.VideoAssetRequest);
            VideoAsset asset = request.Project.Assets.FirstOrDefault(item => item.Id == request.AssetId)
                ?? throw new ArgumentException("The video project does not contain that asset.");
            return JsonSerializer.Serialize(VideoStore(rootPath).ResolveAssetPath(request.Project, asset),
                StrictBridgeJsonContext.Default.String);
        });

    private static VideoProjectStore VideoStore(byte* rootPath) =>
        new(Path.Combine(ReadUtf8(rootPath), "videos"));
}

internal sealed record VideoCreateRequest(Guid? Id, string Title, int Width, int Height, int FrameRate,
    TimeSpan Duration, string RecordingPath, string? ComputerAudioPath, string? MicrophoneAudioPath);

internal sealed record VideoImportRequest(VideoProject Project, VideoAssetKind Kind, string SourcePath,
    TimeSpan Duration);

internal sealed record VideoAssetRequest(VideoProject Project, Guid AssetId);
