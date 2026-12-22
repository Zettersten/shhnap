import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo

/// Writes the screen as H.264 in an MP4. Frames that arrive at another size (a followed window that was resized)
/// are scaled into the fixed canvas, so the file keeps its original width and height.
final class ScreenVideoWriter {
    let url: URL
    let width: Int
    let height: Int
    /// Frames the encoder was not ready for. Real-time capture drops them rather than stalling.
    private(set) var droppedCount = 0
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let context = CIContext()
    private var lastTime: CMTime?

    init(url: URL, width: Int, height: Int, frameRate: Int) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let bitRate = min(max(Int(Double(width * height * frameRate) * 0.1), 4_000_000), 40_000_000)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitRate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: frameRate * 2,
                AVVideoExpectedSourceFrameRateKey: frameRate,
            ] as [String: Any],
        ])
        input.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard writer.startWriting() else {
            throw RecordingError.writerFailed(writer.error?.localizedDescription ?? "The video file could not be created.")
        }
        writer.startSession(atSourceTime: .zero)

        self.url = url
        self.width = width
        self.height = height
        self.writer = writer
        self.input = input
        self.adaptor = adaptor
    }

    func append(_ pixelBuffer: CVPixelBuffer, at time: CMTime) {
        guard writer.status == .writing else { return }
        guard input.isReadyForMoreMediaData else {
            droppedCount += 1
            return
        }
        if let lastTime, time <= lastTime { return }
        let frame: CVPixelBuffer
        if CVPixelBufferGetWidth(pixelBuffer) == width, CVPixelBufferGetHeight(pixelBuffer) == height {
            frame = pixelBuffer
        } else {
            guard let fitted = fitted(pixelBuffer) else { return }
            frame = fitted
        }
        if lastTime == nil, time > .zero {
            // AVAssetWriter drops a leading gap, so hold the first frame from the recording start.
            appendFrame(frame, at: .zero)
        }
        appendFrame(frame, at: time)
    }

    private func appendFrame(_ frame: CVPixelBuffer, at time: CMTime) {
        if adaptor.append(frame, withPresentationTime: time) {
            lastTime = time
        }
    }

    func finish(at duration: CMTime) async throws {
        input.markAsFinished()
        if writer.status == .writing {
            writer.endSession(atSourceTime: max(duration, lastTime ?? .zero))
        }
        try await finishWriting(writer)
    }

    func cancel() {
        writer.cancelWriting()
    }

    /// Aspect-fits a frame of another size onto black at the canvas size.
    private func fitted(_ source: CVPixelBuffer) -> CVPixelBuffer? {
        var output: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary, &output)
        guard let output else { return nil }
        let sourceWidth = CGFloat(CVPixelBufferGetWidth(source))
        let sourceHeight = CGFloat(CVPixelBufferGetHeight(source))
        let scale = min(CGFloat(width) / sourceWidth, CGFloat(height) / sourceHeight)
        let offset = CGAffineTransform(translationX: (CGFloat(width) - sourceWidth * scale) / 2,
                                       y: (CGFloat(height) - sourceHeight * scale) / 2)
        let placed = CIImage(cvPixelBuffer: source)
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale).concatenating(offset))
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        let composed = placed.composited(over: CIImage(color: CIColor.black).cropped(to: canvas))
        context.render(composed, to: output, bounds: canvas, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return output
    }
}

/// Writes one audio stream as AAC in an M4A file. Buffers are retimed onto the recording timeline.
final class AudioStemWriter {
    let url: URL
    /// Buffers the encoder was not ready for.
    private(set) var droppedCount = 0
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let format: CMFormatDescription
    private let sampleRate: Float64
    private var lastTime: CMTime?

    init(url: URL, format: CMFormatDescription) throws {
        let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee
        let sampleRate = description.map { $0.mSampleRate > 0 ? $0.mSampleRate : 48_000 } ?? 48_000
        let channels = min(max(Int(description?.mChannelsPerFrame ?? 2), 1), 2)
        let writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: channels > 1 ? 192_000 : 96_000,
        ], sourceFormatHint: format)
        input.expectsMediaDataInRealTime = true
        writer.add(input)
        guard writer.startWriting() else {
            throw RecordingError.writerFailed(writer.error?.localizedDescription ?? "The audio file could not be created.")
        }
        writer.startSession(atSourceTime: .zero)

        self.url = url
        self.writer = writer
        self.input = input
        self.format = format
        self.sampleRate = sampleRate
    }

    func append(_ sampleBuffer: CMSampleBuffer, at time: CMTime) {
        guard writer.status == .writing else { return }
        guard input.isReadyForMoreMediaData else {
            droppedCount += 1
            return
        }
        if let lastTime, time < lastTime { return }
        guard let retimed = Self.retimed(sampleBuffer, to: time) else { return }
        if lastTime == nil, time > .zero {
            // AVAssetWriter drops a leading gap, so fill it with silence to keep the stem on the recording's timeline.
            appendSilence(frames: Int((time.seconds * sampleRate).rounded()))
        }
        if input.append(retimed) {
            lastTime = time
        }
    }

    private func appendSilence(frames: Int) {
        guard frames > 0, let silence = Self.silence(frames: frames, format: format, sampleRate: sampleRate) else { return }
        if input.append(silence) {
            lastTime = .zero
        }
    }

    func finish(at duration: CMTime) async throws {
        input.markAsFinished()
        if writer.status == .writing {
            writer.endSession(atSourceTime: max(duration, lastTime ?? .zero))
        }
        try await finishWriting(writer)
    }

    func cancel() {
        writer.cancelWriting()
    }

    /// Zeroed PCM in the stem's own layout, timed from zero.
    private static func silence(frames: Int, format: CMFormatDescription, sampleRate: Float64) -> CMSampleBuffer? {
        guard let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              description.mFormatID == kAudioFormatLinearPCM, description.mBytesPerFrame > 0 else { return nil }
        let channels = Int(max(description.mChannelsPerFrame, 1))
        let planar = description.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        let bytesPerSample = Int(description.mBytesPerFrame)
        let byteCount = frames * bytesPerSample * (planar ? channels : 1)
        guard let memory = calloc(byteCount, 1) else { return nil }
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: memory, blockLength: byteCount,
                                           blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
                                           offsetToData: 0, dataLength: byteCount, flags: 0, blockBufferOut: &block)
        guard let block else { return nil }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(sampleRate)),
                                        presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sampleSize = bytesPerSample
        var sample: CMSampleBuffer?
        let status = CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: block, dataReady: true,
                                          makeDataReadyCallback: nil, refcon: nil, formatDescription: format,
                                          sampleCount: frames, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                          sampleSizeEntryCount: 1, sampleSizeArray: &sampleSize, sampleBufferOut: &sample)
        return status == noErr ? sample : nil
    }
    private static func retimed(_ sampleBuffer: CMSampleBuffer, to time: CMTime) -> CMSampleBuffer? {
        var count: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        var timings = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: Int(count))
        if count > 0 {
            CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: count, arrayToFill: &timings, entriesNeededOut: &count)
        }
        if timings.isEmpty {
            timings = [CMSampleTimingInfo(duration: CMSampleBufferGetDuration(sampleBuffer),
                                          presentationTimeStamp: time,
                                          decodeTimeStamp: .invalid)]
        }
        let original = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        for index in timings.indices {
            let entry = timings[index].presentationTimeStamp
            timings[index].presentationTimeStamp = entry.isValid ? time + (entry - original) : time
        }
        var output: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault,
                                                           sampleBuffer: sampleBuffer,
                                                           sampleTimingEntryCount: timings.count,
                                                           sampleTimingArray: &timings,
                                                           sampleBufferOut: &output)
        return status == noErr ? output : nil
    }
}

private func finishWriting(_ writer: AVAssetWriter) async throws {
    await withCheckedContinuation { continuation in
        writer.finishWriting {
            continuation.resume()
        }
    }
    if writer.status == .failed {
        throw RecordingError.writerFailed(writer.error?.localizedDescription ?? "Unknown error")
    }
}
