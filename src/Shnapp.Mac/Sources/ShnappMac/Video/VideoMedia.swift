import AVFoundation
import CoreGraphics
import Foundation

/// Facts Core does not read from media files: duration and pixel size. Durations are truncated to 100 ns ticks, so a clip never runs past its file.
struct VideoMediaInfo: Sendable {
    var duration: VideoTime
    var width: Int
    var height: Int
    var hasVideo: Bool
    var hasAudio: Bool
}

enum VideoMedia {
    static func probe(_ url: URL) async throws -> VideoMediaInfo {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        guard duration.isValid, duration.isNumeric, duration.seconds > 0 else {
            throw VideoEditError("\(url.lastPathComponent) has no readable duration.")
        }
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        var width = 0
        var height = 0
        if let track = videoTracks.first {
            let size = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let applied = size.applying(transform)
            width = Int(abs(applied.width).rounded())
            height = Int(abs(applied.height).rounded())
        }
        return VideoMediaInfo(duration: ticks(of: duration), width: width, height: height,
                              hasVideo: !videoTracks.isEmpty, hasAudio: !audioTracks.isEmpty)
    }

    /// Exact truncation of a CMTime to .NET ticks. Rounding up could let a clip run past its media.
    static func ticks(of time: CMTime) -> VideoTime {
        guard time.timescale > 0 else { return .zero }
        let value = Int64(time.value) * VideoTime.ticksPerSecond / Int64(time.timescale)
        return VideoTime(ticks: value)
    }

    /// Writes 16-bit PCM WAV, the only stem format Core accepts. Source audio can be any format AVFoundation reads.
    static func writeWAV(from source: URL, to destination: URL) throws {
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let output = try AVAudioFile(forWriting: destination, settings: settings,
                                     commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_384) else {
            throw VideoEditError("The audio could not be read.")
        }
        while input.framePosition < input.length {
            let remaining = AVAudioFrameCount(min(Int64(buffer.frameCapacity), input.length - input.framePosition))
            try input.read(into: buffer, frameCount: remaining)
            if buffer.frameLength == 0 { break }
            try output.write(from: buffer)
        }
    }

    /// Re-wraps any AVFoundation movie as MP4 without re-encoding. Core accepts only MP4 video.
    static func writeMP4(from source: URL, to destination: URL) async throws {
        let asset = AVURLAsset(url: source)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw VideoEditError("\(source.lastPathComponent) cannot be converted to MP4.")
        }
        try await session.export(to: destination, as: .mp4)
    }

    static func writePNG(from source: URL, to destination: URL) throws {
        guard let image = ImageFiles.readImage(at: source) else {
            throw VideoEditError("\(source.lastPathComponent) is not a readable image.")
        }
        try ImageFiles.writePNG(image, to: destination)
    }
}
