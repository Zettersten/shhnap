import AVFoundation
import CoreVideo
import Foundation

extension VideoTime {
    var cmTime: CMTime {
        CMTime(value: ticks, timescale: CMTimeScale(VideoTime.ticksPerSecond))
    }
}

/// An audio-only composition of the project's unmuted audio segments, with gain applied through an audio mix.
/// The preview plays it, and the exporter reads it.
enum VideoAudio {
    static func composition(root: URL, project: VideoProject) async throws -> (AVMutableComposition, AVAudioMix?) {
        let composition = AVMutableComposition()
        var parameters: [AVMutableAudioMixInputParameters] = []
        for segment in project.audioSegments where !segment.muted {
            let url = try CoreBridge.videoAssetURL(root: root, project: project, assetId: segment.assetId)
            let asset = AVURLAsset(url: url)
            guard let source = try await asset.loadTracks(withMediaType: .audio).first,
                  let track = composition.addMutableTrack(withMediaType: .audio,
                                                          preferredTrackID: kCMPersistentTrackID_Invalid)
            else { continue }
            do {
                try track.insertTimeRange(
                    CMTimeRange(start: segment.sourceIn.cmTime, end: segment.sourceOut.cmTime),
                    of: source, at: segment.start.cmTime)
            } catch {
                composition.removeTrack(track)
                continue
            }
            let input = AVMutableAudioMixInputParameters(track: track)
            input.setVolume(Float(segment.gain), at: .zero)
            parameters.append(input)
        }
        let mix: AVAudioMix? = parameters.isEmpty ? nil : {
            let mix = AVMutableAudioMix()
            mix.inputParameters = parameters
            return mix
        }()
        return (composition, mix)
    }
}

/// Renders a project to an H.264 MP4 at the project's size and frame rate. Video frames come from `VideoRenderer`, so export matches the preview.
enum VideoExporter {
    static func export(root: URL, project: VideoProject, to destination: URL,
                       progress: @escaping @Sendable (Double) -> Void) async throws {
        let duration = project.duration
        guard duration > .zero else { throw VideoEditError("The video has nothing to export.") }
        let fps = project.frameRate
        let frameCount = Int((Double(duration.ticks) * Double(fps) / Double(VideoTime.ticksPerSecond)).rounded(.up))

        try? FileManager.default.removeItem(at: destination)
        let writer = try AVAssetWriter(outputURL: destination, fileType: .mp4)
        let bitrate = min(40_000_000, Int(Double(project.width * project.height * fps) * 0.12))
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: project.width,
            AVVideoHeightKey: project.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoMaxKeyFrameIntervalKey: fps,
            ],
        ])
        videoInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: project.width,
            kCVPixelBufferHeightKey as String: project.height,
        ])
        writer.add(videoInput)

        let (audioComposition, audioMix) = try await VideoAudio.composition(root: root, project: project)
        let audioTracks = audioComposition.tracks(withMediaType: .audio)
        let audioInput: AVAssetWriterInput? = audioTracks.isEmpty ? nil : AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVNumberOfChannelsKey: 2,
            AVSampleRateKey: 48_000,
            AVEncoderBitRateKey: 192_000,
        ])
        if let audioInput {
            audioInput.expectsMediaDataInRealTime = false
            writer.add(audioInput)
        }

        guard writer.startWriting() else {
            throw writer.error ?? VideoEditError("The MP4 could not be started.")
        }
        writer.startSession(atSourceTime: .zero)

        let renderer = VideoRenderer(root: root)
        async let audioDone: Void = feedAudioIfPresent(audioInput, composition: audioComposition, tracks: audioTracks, mix: audioMix)

        do {
            for index in 0..<frameCount {
                try Task.checkCancellation()
                let time = VideoTime(ticks: Int64(index) * VideoTime.ticksPerSecond / Int64(fps))
                guard let pool = adaptor.pixelBufferPool else {
                    throw VideoEditError("The MP4 writer has no frame buffers.")
                }
                var buffer: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
                guard let buffer else { throw VideoEditError("A video frame could not be allocated.") }
                try await renderer.render(project, at: time, into: buffer)
                while !videoInput.isReadyForMoreMediaData {
                    try await Task.sleep(for: .milliseconds(2))
                }
                adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps)))
                progress(Double(index + 1) / Double(frameCount))
            }
            videoInput.markAsFinished()
            try await audioDone
        } catch {
            writer.cancelWriting()
            throw error
        }

        await writer.finishWriting()
        if writer.status != .completed {
            throw writer.error ?? VideoEditError("The MP4 could not be finished.")
        }
    }

    private static func feedAudioIfPresent(_ input: AVAssetWriterInput?, composition: AVComposition,
                                           tracks: [AVAssetTrack], mix: AVAudioMix?) async throws {
        guard let input else { return }
        try await feedAudio(composition: composition, tracks: tracks, mix: mix, into: input)
    }

    private static func feedAudio(composition: AVComposition, tracks: [AVAssetTrack], mix: AVAudioMix?,
                                  into input: AVAssetWriterInput) async throws {
        let reader = try AVAssetReader(asset: composition)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: nil)
        output.audioMix = mix
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? VideoEditError("The audio could not be read for export.")
        }
        while true {
            try Task.checkCancellation()
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(2))
            }
            guard let sample = output.copyNextSampleBuffer() else { break }
            input.append(sample)
        }
        input.markAsFinished()
    }
}
