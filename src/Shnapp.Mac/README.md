# Shnapp for macOS

A native macOS app that sits beside the Windows app. It uses SwiftUI and AppKit for the interface, and the shared `Shnapp.Core` library (through `Shnapp.CoreBridge`) for documents, validation and the library. Documents are written in the same format the Windows app reads.

## Requirements

- Apple Silicon Mac running macOS 26 or later
- .NET SDK matching `global.json`
- Swift 6.2 toolchain (Command Line Tools is enough; Xcode is not required)

## Build and run

```sh
src/Shnapp.Mac/scripts/build-app.sh
open src/Shnapp.Mac/build/Shnapp.app
```

The script publishes `Shnapp.CoreBridge` as a NativeAOT dylib, builds the SwiftUI package, and assembles `build/Shnapp.app`. The bundle is ad-hoc signed only; there is no Developer ID signing or notarization yet.

Capturing needs **Screen Recording** permission for Shnapp in System Settings → Privacy & Security. Ad-hoc signing can make macOS forget that permission after a rebuild, so you may need to grant it again.

## Features

- **Global shortcuts** (work in the background): `⌃⇧2` region, `⌃⇧3` display under the pointer, `⌃⇧4` window, `⌃⇧5` camera photo. Video: `⌥⇧2` region, `⌥⇧3` display, `⌥⇧4` window. Esc cancels a recording. The menu bar item offers the same actions, plus Settings and the library.
- **Capture**: the screen freezes while you choose. Region and window captures crop the frozen image, so overlapping content is included, as on Windows.
- **Camera**: a photo panel with a live preview (Return takes the photo, Esc cancels). The photo opens as an editable shnapp.
- **Recording**: screen video through ScreenCaptureKit, with optional computer-audio and microphone stems written as separate files. A recording bar shows elapsed time and offers pause, resume, stop and cancel. Finished recordings become video projects in the library.
- **Library**: grid (four sizes) or list, sorted by date, name, size or dimensions. Screenshots and Videos filters, multi-select with bulk delete, rename, share, clone, copy path, show in Finder, and back/forward navigation.
- **Screenshot editor**: select, move and resize; multi-select with marquee; rectangles, ellipses, lines, arrows, text with bold, italic and underline, numbered steps, callouts, magnifiers, 24 basic shapes, and privacy marks (cover, blur, pixelate). Rotate, flip, crop, paste text or images, flatten, and window shadows. The inspector sets colour, width, fill, fonts and more. Undo and redo, duplicate, autosave, copy, and export PNG. Ctrl+Shift+G shows recent shnapps.
- **Video editor**: a timeline with visual and audio rows, trim, split, cut, move, locks, visibility, mute, and snapping. Transitions (fade, dip, slide, zoom), text overlays, crop shapes, separate audio tracks, and MP4 export at the recording's size.
- **Settings** (Cmd+,): General (theme, start on login), Shortcuts, Recording (computer audio, microphone, pointer, frame rate), Camera, and About. Settings are saved in the library folder and shared with the Windows format.

Still to do: Print Screen (macOS reserves the key; the setting is stored but cannot be used), updates on macOS, and several video editor refinements listed in the code's notes. Permissions: Screen Recording for capture and recording, Camera for photos, Microphone for recording audio.

## Library location

The app reads `~/Library/Application Support/Shnapp`, the equivalent of the Windows `LocalApplicationData\Shnapp`. Set `SHNAPP_LIBRARY_ROOT` to use another folder.

## Developer hooks

- `SHNAPP_OPEN_DOCUMENT=<id>` opens that document's editor at launch.
- `SHNAPP_EXPORT_FLATTENED=<file.png>` with `SHNAPP_OPEN_DOCUMENT` writes the flattened image to that file instead of opening a window.

## Releases

`.github/workflows/macos.yml` builds `Shnapp-macos-<version>-arm64.dmg` on pushes to `main` and on pull requests that touch the macOS, bridge or core sources. The DMG is uploaded as a workflow artifact.

To publish, push a tag named `macos-v<version>` that matches `CFBundleShortVersionString` in `Resources/Info.plist` and is reachable from `main`, for example `macos-v2.1.0`. The workflow attaches the DMG and its SHA-256 to a GitHub release with that tag. The release is marked "not latest", so the Windows download links are unaffected. You can also rebuild an existing tag from the Actions tab with the `release_tag` input.

Homebrew: once the `Zettersten/homebrew-shnapp` tap exists, `brew install --cask zettersten/shnapp/shnapp` installs the latest macOS release. The cask template lives in `packaging/homebrew/`, and the workflow updates the tap after each release. See `packaging/README.md`.

Signing is not configured yet. `scripts/sign-macos.sh` is the signing hook: it stays a no-op until the repository variable `MACOS_CODESIGN_IDENTITY` is set. Notarization and the camera and microphone entitlements are listed as TODOs in that script. The release notes say the build is unsigned until then.

## Layout

- `Sources/CShnappCore/include/ShnappCore.h`: C declarations for the bridge
- `Sources/ShnappMac/Core/`: bridge wrappers, document, settings and video models, library store, image files
- `Sources/ShnappMac/Capture/`: ScreenCaptureKit stills, frozen-screen selection, global hotkeys
- `Sources/ShnappMac/Recording/`: screen recorder, audio stems, timeline, recording bar, recording hand-off
- `Sources/ShnappMac/Camera/`: device discovery, photo panel, editor photo grab
- `Sources/ShnappMac/Editor/`: screenshot editor (geometry, painter shared by canvas and export, models, views, tools)
- `Sources/ShnappMac/Video/`: video library, video editor, timeline, transitions, import and export
- `Sources/ShnappMac/Library/`: library window, sorting, selection, navigation
- `Sources/ShnappMac/Settings/`: settings window and model
- `Sources/ShnappMac/App/`: app entry point and menu bar
- `docs/VIDEO_BRIDGE.md`: the video bridge contract
- `Resources/Info.plist`: bundle metadata and privacy strings
- `scripts/build-app.sh`: end-to-end build
