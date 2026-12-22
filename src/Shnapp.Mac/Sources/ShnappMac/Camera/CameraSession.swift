@preconcurrency import AVFoundation
import CoreGraphics
import Foundation

/// Carries an AVCaptureSession onto the session queue. Only that queue touches it after start.
private final class SessionBox: @unchecked Sendable {
    let session: AVCaptureSession

    init(_ session: AVCaptureSession) {
        self.session = session
    }
}

/// One AVCaptureSession for one camera. Start and stop block on a private queue, not the main thread.
@MainActor
final class CameraSession {
    var onFailure: (@MainActor (CameraError) -> Void)?

    private let device: AVCaptureDevice
    private let input: AVCaptureDeviceInput
    private let captureSession = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private let sessionQueue = DispatchQueue(label: "com.nenvy.shnapp.mac.camera-session")
    private var photoDelegate: PhotoCaptureDelegate?
    private var observers: [NSObjectProtocol] = []

    var previewSession: AVCaptureSession { captureSession }

    init(device: AVCaptureDevice) throws {
        self.device = device
        do {
            input = try AVCaptureDeviceInput(device: device)
        } catch {
            throw CameraError.unavailable
        }
    }

    func start() async throws {
        guard captureSession.canAddInput(input), captureSession.canAddOutput(photoOutput) else {
            throw CameraError.unavailable
        }
        captureSession.beginConfiguration()
        if captureSession.canSetSessionPreset(.photo) {
            captureSession.sessionPreset = .photo
        }
        captureSession.addInput(input)
        captureSession.addOutput(photoOutput)
        captureSession.commitConfiguration()

        // Preview and photo stay unmirrored, as the Windows app shows them.
        for connection in captureSession.connections where connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }

        let box = SessionBox(captureSession)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                box.session.startRunning()
                continuation.resume()
            }
        }
        guard captureSession.isRunning else { throw CameraError.unavailable }
        observeFailures()
    }

    func takePhoto() async throws -> CGImage {
        let settings = AVCapturePhotoSettings()
        return try await withCheckedThrowingContinuation { continuation in
            let delegate = PhotoCaptureDelegate(continuation: continuation)
            photoDelegate = delegate
            photoOutput.capturePhoto(with: settings, delegate: delegate)
        }
    }

    func stop() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        onFailure = nil
        photoDelegate?.finish(.failure(CameraError.cancelled))
        photoDelegate = nil

        let box = SessionBox(captureSession)
        sessionQueue.async {
            if box.session.isRunning {
                box.session.stopRunning()
            }
        }
    }

    private func observeFailures() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: AVCaptureDevice.wasDisconnectedNotification, object: device, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.onFailure?(.stopped) }
        })
        observers.append(center.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification, object: captureSession, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.onFailure?(.stopped) }
        })
    }
}

/// AVFoundation calls this on its own queue. `finish` resumes the waiting take exactly once.
private final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<CGImage, Error>?

    init(continuation: CheckedContinuation<CGImage, Error>) {
        self.continuation = continuation
    }

    func finish(_ result: Result<CGImage, Error>) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(with: result)
    }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        guard error == nil, let image = photo.cgImageRepresentation() else {
            finish(.failure(CameraError.captureFailed))
            return
        }
        finish(.success(image))
    }
}
