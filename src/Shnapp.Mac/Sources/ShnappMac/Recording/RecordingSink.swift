import AVFoundation
import CoreMedia
@preconcurrency import ScreenCaptureKit

/// Receives screen, computer-audio and microphone buffers on one serial queue, drops paused time and writes each stream.
final class RecordingSink: NSObject, SCStreamOutput, SCStreamDelegate, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    struct Writers {
        let screen: ScreenVideoWriter?
        let stems: [AudioStem: AudioStemWriter]
    }

    let queue = DispatchQueue(label: "com.nenvy.shnapp.mac.recording.samples", qos: .userInitiated)

    private let directory: URL
    private let width: Int
    private let height: Int
    private let frameRate: Int
    private let onFailure: @Sendable (Error) -> Void
    private var timeline: RecordingTimeline
    private var accepting = true
    private var screenWriter: ScreenVideoWriter?
    private var stems: [AudioStem: AudioStemWriter] = [:]
    private var microphoneClock: CMClock?
    private var microphoneSession: AVCaptureSession?

    init(directory: URL, width: Int, height: Int, frameRate: Int, origin: CMTime,
         onFailure: @escaping @Sendable (Error) -> Void) {
        self.directory = directory
        self.width = width
        self.height = height
        self.frameRate = frameRate
        self.timeline = RecordingTimeline(origin: origin)
        self.onFailure = onFailure
        super.init()
    }

    func pause(at host: CMTime) {
        queue.async {
            self.timeline.pause(at: host)
        }
    }

    func resume(at host: CMTime) {
        queue.async {
            self.timeline.resume(at: host)
        }
    }

    /// Stops accepting buffers and hands the writers to the caller. Call after the streams have stopped.
    func closeWriters() -> Writers {
        queue.sync {
            accepting = false
            let writers = Writers(screen: screenWriter, stems: stems)
            screenWriter = nil
            stems = [:]
            return writers
        }
    }

    func startMicrophone(deviceID: String?) throws {
        let device = deviceID.flatMap { AVCaptureDevice(uniqueID: $0) } ?? AVCaptureDevice.default(for: .audio)
        guard let device else {
            throw RecordingError.microphoneUnavailable
        }
        let input = try AVCaptureDeviceInput(device: device)
        let session = AVCaptureSession()
        let output = AVCaptureAudioDataOutput()
        guard session.canAddInput(input), session.canAddOutput(output) else {
            throw RecordingError.microphoneUnavailable
        }
        session.beginConfiguration()
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()
        output.setSampleBufferDelegate(self, queue: queue)
        let clock = session.synchronizationClock
        queue.sync {
            microphoneClock = clock
        }
        microphoneSession = session
        DispatchQueue.global(qos: .userInitiated).async {
            session.startRunning()
        }
    }

    func stopMicrophone() async {
        guard let session = microphoneSession else { return }
        microphoneSession = nil
        await Task.detached { session.stopRunning() }.value
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard accepting, sampleBuffer.isValid else { return }
        switch type {
        case .screen:
            guard Self.isComplete(sampleBuffer), let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            appendVideo(pixelBuffer, host: CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        case .audio:
            appendAudio(sampleBuffer, stem: .computer, host: CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        default:
            break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async {
            self.fail(error)
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard accepting, let clock = microphoneClock else { return }
        let host = CMSyncConvertTime(CMSampleBufferGetPresentationTimeStamp(sampleBuffer), from: clock,
                                     to: CMClockGetHostTimeClock())
        appendAudio(sampleBuffer, stem: .microphone, host: host)
    }

    private static func isComplete(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[SCStreamFrameInfo.status] as? Int else { return false }
        return SCFrameStatus(rawValue: raw) == .complete
    }

    private func appendVideo(_ pixelBuffer: CVPixelBuffer, host: CMTime) {
        guard let time = timeline.recordingTime(for: host) else { return }
        if screenWriter == nil {
            do {
                screenWriter = try ScreenVideoWriter(url: directory.appending(path: RecordingLayout.screenFileName),
                                                     width: width, height: height, frameRate: frameRate)
            } catch {
                fail(error)
                return
            }
        }
        screenWriter?.append(pixelBuffer, at: time)
    }

    private func appendAudio(_ sampleBuffer: CMSampleBuffer, stem: AudioStem, host: CMTime) {
        guard let time = timeline.recordingTime(for: host) else { return }
        if stems[stem] == nil {
            guard let format = CMSampleBufferGetFormatDescription(sampleBuffer) else { return }
            do {
                stems[stem] = try AudioStemWriter(url: directory.appending(path: stem.fileName), format: format)
            } catch {
                fail(error)
                return
            }
        }
        stems[stem]?.append(sampleBuffer, at: time)
    }

    private func fail(_ error: Error) {
        guard accepting else { return }
        accepting = false
        onFailure(error)
    }
}
