# Video bridge: exports, JSON, and storage

This is the contract between `Shnapp.Core` (video projects and settings), the C bridge (`Shnapp.CoreBridge`), and the Swift code in `ShnappMac/Core/`. Build the video editor from this file. The Core is the authority: it validates every project on save and on open. Swift code must not try to be cleverer than Core.

## Calling convention

- Every export takes UTF-8 C strings and returns a `char *` that the caller frees with `shnapp_string_free`.
- Each response is `{"ok":true,"value":...}` or `{"ok":false,"error":"..."}`. `value` is `null` for saves.
- The Swift wrappers (`CoreBridge` in `Core/CoreBridge.swift`, `Core/VideoBridge.swift`, `Core/Settings.swift`) are synchronous. Call them from a background task, never from the main actor. Failures throw `CoreBridgeError.failed(message)`, where `message` is Core's text.
- `root` is the same library root that documents use (`~/Library/Application Support/Shnapp`, or `SHNAPP_LIBRARY_ROOT`). Video projects live in `<root>/videos`, and the bridge adds `videos` itself. Pass the library root, not the videos folder.

## Exports

| C export | Arguments | `value` | Swift wrapper |
|---|---|---|---|
| `shnapp_load_settings` | `root` | `ShnappSettings` | `CoreBridge.loadSettings(root:)` |
| `shnapp_save_settings` | `root`, settings JSON | `null` | `CoreBridge.saveSettings(root:settings:)` |
| `shnapp_list_video_projects` | `root` | `VideoProjectSummary[]`, newest first | `listVideoProjects(root:)` |
| `shnapp_open_video_project` | `root`, project id | `VideoProject` | `openVideoProject(root:id:)` |
| `shnapp_save_video_project` | `root`, `VideoProject` JSON | `null` | `saveVideoProject(root:project:)` |
| `shnapp_create_video_project` | `root`, create request | `VideoProject` (saved) | `createVideoProject(root:request:)` |
| `shnapp_prepare_video_project_directory` | `root`, project id | directory path (created) | `prepareVideoProjectDirectory(root:id:)` |
| `shnapp_video_project_directory` | `root`, project id | directory path (not created) | `videoProjectDirectory(root:id:)` |
| `shnapp_import_video_asset` | `root`, import request | `VideoAsset` (not yet in the project) | `importVideoAsset(root:request:)` |
| `shnapp_video_asset_path` | `root`, asset request | absolute path of the asset file | `videoAssetURL(root:project:assetId:)` |

There is **no delete export**. Core has no API to delete a video project, and the Windows app does not delete finished ones either. Do not offer deletion without a Core change.

## Request shapes

Requests are validated strictly. An unknown key is an error, so send only the keys listed here.

**Create** (`VideoCreateRequest`):
```json
{"id":"<uuid>","title":"Capture","width":1920,"height":1080,"frameRate":60,
 "duration":"00:00:12.5000000","recordingPath":"source.mp4",
 "computerAudioPath":"source.system.wav","microphoneAudioPath":"source.microphone.wav"}
```
`computerAudioPath` and `microphoneAudioPath` may be omitted. Paths are relative to the project directory. Always pass `id` (the directory from `prepareVideoProjectDirectory` is keyed by it). Core checks that each file exists, so write the media first.

**Import** (`VideoImportRequest`):
```json
{"project":{...VideoProject...},"kind":"ImportedVideo",
 "sourcePath":"/Users/me/Movies/clip.mp4","duration":"00:00:05"}
```
Core copies `sourcePath` into the project as `assets/<32-hex>.<ext>`. The source file is not changed.

**Asset path** (`VideoAssetRequest`):
```json
{"project":{...VideoProject...},"assetId":"<uuid>"}
```

**Settings**: the `ShnappSettings` JSON (see the Swift type in `Core/Settings.swift`).

## JSON shapes

Core's naming: camelCase keys; enums are written as their names (`"ImportedVideo"`, `"Rectangle"`); `TimeSpan` values are .NET constant format; `Guid` values are standard hyphenated UUIDs; `DateTimeOffset` values are ISO 8601 with an offset. Core's own output has `"displayName": null` and similar explicit nulls. Swift omits nil optionals, which Core reads the same way.

- **TimeSpan** (`VideoTime` in Swift): `[-][d.]hh:mm:ss[.fffffff]`, for example `"00:00:02"`, `"00:00:00.5000000"`, `"1.02:03:04"`. Stored as exact 100 ns ticks.
- **Dates** (`createdAt`): Core writes `"2026-12-21T19:58:22.927+00:00"`. Swift writes `"...Z"` with milliseconds. Core must receive a zero offset.

Full project (`VideoProject`):
```json
{
  "schemaVersion": 1,
  "id": "<uuid>",
  "title": "Capture",
  "createdAt": "2026-12-21T19:58:22.927+00:00",
  "width": 1920, "height": 1080, "frameRate": 30,
  "assets": [
    {"id":"<uuid>","kind":"Recording","relativePath":"source.mp4","duration":"00:00:12","displayName":null}
  ],
  "videoSegments": [
    {"id":"<uuid>","assetId":"<uuid>","start":"00:00:00","sourceIn":"00:00:00","sourceOut":"00:00:12","fadeIn":"00:00:00","fadeOut":"00:00:00"}
  ],
  "audioSegments": [
    {"id":"<uuid>","assetId":"<uuid>","start":"00:00:00","sourceIn":"00:00:00","sourceOut":"00:00:12","gain":1,"muted":false}
  ],
  "imageOverlays": [],
  "textOverlays": [],
  "transitions": [],
  "videoOverlays": [],
  "hiddenLayerIds": [],
  "trackOrder": [],
  "lockedTrackIds": []
}
```
`duration` on the project and on segments is computed and never written. Core rejects it.

Other shapes:

- `VideoOverlay`: `id, assetId, start, sourceIn, sourceOut, bounds, zIndex, layerId, sourceCrop?, shape, shapeOriginalBounds?, shapeOriginalCrop?`
- `AudioSegment`: `id, assetId, start, sourceIn, sourceOut, gain, muted`
- `ImageOverlay`: `id, assetId, start, duration, bounds, zIndex, layerId, sourceCrop?`
- `TextOverlay`: `id, start, duration, text, bounds, fontSize, color, alignment, zIndex, fontFamily, bold, italic, backgroundColor?, padding, borderColor?, borderThickness, cornerRadius, layerId`
- `VideoTransition`: `id, lane, outgoingId, incomingId, effect, duration`
- `VideoRect`: `{"x","y","width","height"}` (doubles)
- `VideoProjectSummary`: `id, title, createdAt, duration, width, height, recordingRelativePath`
- Enums: `VideoAssetKind` = Recording, ComputerAudio, MicrophoneAudio, ImportedAudio, Image, ImportedVideo. `VideoOverlayShape` = Rectangle, Square, Circle, Squircle, Oval, RoundedRectangle. `TextOverlayAlignment` = Left, Center, Right. `VideoTransitionLane` = Video, Image, Text, VideoOverlay. `VideoTransitionEffect` = Fade, DipToBlack, DipToWhite, SlideLeft, SlideRight, SlideUp, SlideDown, ZoomIn, ZoomOut.

Swift names: `VideoAsset`, `VideoSegment`, `VideoOverlay`, `VideoAudioSegment`, `VideoImageOverlay`, `VideoTextOverlay`, `VideoTransition`, `VideoProject`, `VideoProjectSummary`, `VideoRect`, `VideoTime`. The `Video` prefix avoids clashes with editor views.

Settings (`ShnappSettings`): `startOnLogin, theme ("System"|"Light"|"Dark"), autoCopy, windowShadow, printScreenEnabled, printScreenMode ("Window"|"FullScreen"|"Region"), videoCaptureSystemAudio, videoCaptureMicrophone, videoFrameRate (legacy, omitted when absent), videoCaptureCursor, videoMicrophoneSourceId?, videoCaptureCamera, cameraSourceId?`. Core writes `settings.json` as `{"schemaVersion":1,"settings":{...}}`.

## What a valid project needs

Core's rules (checked on save and on open). Violations are reported with Core's message.

Project:
- `schemaVersion` is 1. `id` is not the empty UUID. `title` is already trimmed, 1–120 characters, with no control characters.
- `createdAt` has a zero offset.
- `width` and `height` are each 1–16,384. `frameRate` is 30, 60, or 120.
- Whole edit length is at most 7 days.
- Timeline items are bounded: at most 4,096 assets and 16,384 items per list.

Assets:
- Exactly one `Recording` asset (an MP4). At most one `ComputerAudio` and one `MicrophoneAudio` (both WAV).
- Imported kinds: `ImportedVideo` is MP4; `ImportedAudio` is WAV, MP3, or FLAC; `Image` is PNG, JPG, or JPEG.
- `id` values are unique. `relativePath` values are unique (case-insensitively).
- `relativePath`: forward slashes, not rooted, no `.`/`..` segments, no empty segments, no `<>:"|?*` or control characters, no trailing dot or space, no reserved names (CON, PRN, AUX, NUL, COM1–9, LPT1–9), each segment at most 255 characters.
- Duration: an `Image` must have zero duration. Every other kind needs a positive duration of at most 7 days.
- `displayName` is optional. If present, it is trimmed, 1–120 characters, with no control characters.
- Each file must exist in the project directory at save and open time. Links are rejected.

Timeline:
- `videoSegments` has at least one item and the total length is positive. Each segment references a `Recording` or `ImportedVideo` asset, with `0 ≤ sourceIn < sourceOut ≤ asset.duration`.
- Primary video segments cannot overlap.
- Fades are 0–5 seconds, and `fadeIn + fadeOut ≤ duration`.
- `videoOverlays` reference `Recording` or `ImportedVideo` assets, with the same source-interval rule. `zIndex` is 0–1,000,000. Bounds are finite, with width and height in (0, 65,536], and |x|, |y| ≤ 65,536. `sourceCrop` is normalized to [0, 1]. Overlays on one layer (by `layerId`, or by `id` when `layerId` is empty) cannot overlap in time.
- `audioSegments` reference an audio asset with the same source-interval rule. `gain` is 0–4.
- `imageOverlays` reference `Image` assets. `start ≥ 0`, `duration > 0`, and `start + duration ≤ 7 days`. `zIndex` is 0–1,000,000.
- `textOverlays`: `text` is 1–1,024 characters, not blank, with no control characters other than CR, LF, and tab. `fontSize` is 1–1,024. `color` is exactly `#RRGGBB`. `backgroundColor` and `borderColor` are `#RRGGBB` or `#AARRGGBB`. `padding` ≤ 256, `borderThickness` ≤ 64, `cornerRadius` ≤ 512. `fontFamily` is 1–128 characters, trimmed.
- **Every item id is unique across all of `videoSegments`, `videoOverlays`, `audioSegments`, `imageOverlays`, `textOverlays`, and `transitions`.** This is easy to break when copying clips.
- `transitions` must fit two touching clips on one lane. Each clip edge takes at most one transition. Transitions at both ends of a clip cannot overlap.
- `hiddenLayerIds`, `trackOrder`, and `lockedTrackIds` contain unique ids. `trackOrder` and `lockedTrackIds` may only name existing tracks.
- The original recording (track id = the nil UUID) must stay below every visual layer. Only audio tracks may sit under it.

Missing keys on open get defaults: `frameRate` 30, the optional arrays empty, `fontFamily` "Segoe UI Variable Display", and so on. Swift's models follow the same defaults. Core rejects any unknown key in `project.json`, and so do the bridge's strict contexts.

## Storage layout

```
<root>/
  settings.json                      {"schemaVersion":1,"settings":{...}}
  videos/
    <32-hex GUID, no dashes>/
      project.json                   the VideoProject, replaced atomically
      source.mp4                     recording (Windows naming, by convention)
      source.system.wav              computer audio stem (convention)
      source.microphone.wav          microphone stem (convention)
      assets/<32-hex>.<ext>          imported media (immutable)
```

- The recording and stems can be named anything, as long as the relative path is valid. Use the convention above to match the Windows app.
- Temporary files `.project-*.tmp` and `.import-*.tmp` appear during writes. They are ignored by listing.
- `ListAsync` skips any directory that cannot be opened (no `project.json`, invalid JSON, missing media). A broken project never hides good ones.
- Media files are immutable once referenced. Editing never rewrites them; you add an asset and save.

## Import and create flow

1. Create: `prepareVideoProjectDirectory(root, id)`, write the recording (and stems) into that directory, read the durations, then `createVideoProject`. Core validates and saves; the result is the saved project.
2. Import: call `importVideoAsset` with the current project and the source path. Set `displayName` on the returned asset. Append it to `assets`, add the clip (for example a `VideoOverlay` referencing it), then call `saveVideoProject` with the complete project.
3. Playback or export: `videoAssetURL(root, project, assetId)` gives the file path. Pass only the project you have validated.

`importVideoAsset` does not add the asset to the project. A project that is not saved yet can still be used as input.

## Durations and media probing

Core does not read media. The caller supplies `duration`, `width`, and `height`. Read them with AVFoundation (`AVURLAsset`) before calling Core. Images use zero duration. Core only checks that a duration is positive and within 7 days. A wrong duration can produce clips that run past the real media, so probe carefully.

Import size limits (Core): images 128 MiB, imported audio 4 GiB, imported video 32 GiB.

## Verified

`Core/` harness tests cover settings round trip, time format, create and list (failed creates do not show), open, import (video and image), save and reopen, and rejection of invalid projects (zero width, bad frame rate, unnormalized title, source beyond asset, traversal path, missing file), with the file left unchanged. They also cover Core's rejection of unknown keys and missing projects, and skipping of incomplete directories.
