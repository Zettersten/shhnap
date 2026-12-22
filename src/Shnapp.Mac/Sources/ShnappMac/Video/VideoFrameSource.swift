import AVFoundation
import CoreImage
import CoreVideo

/// Hands out the video frame at or before each requested time from one source file.
/// Reads forward and restarts only when asked for a time before the last frame it handed out.
/// Used by one actor at a time, so it needs no locking.
final class VideoFrameSource {
    private let asset: AVURLAsset
    private let track: AVAssetTrack
    private let duration: Double
    private let orientation: CGAffineTransform
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    private var pending: CMSampleBuffer?
    private var current: CVPixelBuffer?
    private var currentTime: Double = -.infinity
    private var restartedAt: Double = 0

    private init(asset: AVURLAsset, track: AVAssetTrack, duration: Double, orientation: CGAffineTransform) {
        self.asset = asset
        self.track = track
        self.duration = duration
        self.orientation = orientation
    }

    static func make(url: URL) async throws -> VideoFrameSource {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw VideoEditError("\(url.lastPathComponent) has no video track.")
        }
        let duration = try await asset.load(.duration).seconds
        let orientation = try await track.load(.preferredTransform)
        return VideoFrameSource(asset: asset, track: track, duration: duration.isFinite ? duration : 0,
                                orientation: orientation)
    }

    /// The frame shown at `seconds` of source time, turned upright by the track's preferred transform.
    /// Track readers return frames in the encoded orientation, so rotated media needs this step.
    func image(at seconds: Double) -> CIImage? {
        guard let buffer = frame(at: seconds) else { return nil }
        let image = CIImage(cvPixelBuffer: buffer)
        guard !orientation.isIdentity else { return image }
        return image.transformed(by: Self.uprightTransform(orientation, extent: image.extent))
    }

    /// Maps a frame's Core Image coordinates (bottom-left origin) into display orientation.
    /// `preferredTransform` is written for top-left-origin pixels, so the frame is flipped before and after it.
    static func uprightTransform(_ preferred: CGAffineTransform, extent: CGRect) -> CGAffineTransform {
        let flipIn = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: extent.height)
        let display = CGRect(origin: .zero, size: extent.size).applying(preferred)
        let flipOut = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: display.height)
        return CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
            .concatenating(flipIn)
            .concatenating(preferred)
            .concatenating(CGAffineTransform(translationX: -display.minX, y: -display.minY))
            .concatenating(flipOut)
    }

    /// The frame shown at `seconds` of source time. Times past the end give the last frame.
    func frame(at seconds: Double) -> CVPixelBuffer? {
        let target = min(max(seconds, 0), max(duration - 0.0001, 0))
        if reader == nil || target < currentTime {
            restart(at: max(0, target - 1))
        }
        if advance(to: target) == nil, restartedAt > 0 {
            restart(at: 0)
            _ = advance(to: target)
        }
        return current
    }

    @discardableResult
    private func advance(to target: Double) -> CVPixelBuffer? {
        guard let output else { return nil }
        while true {
            let sample = pending ?? output.copyNextSampleBuffer()
            pending = nil
            guard let sample else { break }
            let presentation = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            if presentation > target + 0.0005 {
                pending = sample
                break
            }
            if let buffer = CMSampleBufferGetImageBuffer(sample) {
                current = buffer
                currentTime = presentation
            }
        }
        return current
    }

    private func restart(at start: Double) {
        reader?.cancelReading()
        pending = nil
        currentTime = -.infinity
        guard let newReader = try? AVAssetReader(asset: asset) else {
            reader = nil
            output = nil
            return
        }
        newReader.timeRange = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 600),
            duration: CMTime(seconds: max(duration - start, 0.001), preferredTimescale: 600))
        let newOutput = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        newOutput.alwaysCopiesSampleData = false
        newReader.add(newOutput)
        newReader.startReading()
        reader = newReader
        output = newOutput
        restartedAt = start
    }
}
