import AVFoundation
import CoreImage

/// Retain just the newest frame when the window is busy, resized or occluded.
final class FrameRelay {
    private let lock = NSLock()
    private var latest: CIImage?
    private var pending = false
    var onDisplay: (() -> Void)?

    var image: CIImage? { lock.withLock { latest } }

    func present(_ image: CIImage?) {
        let schedule = lock.withLock {
            latest = image
            if pending { return false }
            pending = true
            return true
        }
        if schedule {
            DispatchQueue.main.async {
                self.lock.withLock { self.pending = false }
                self.onDisplay?()
            }
        }
    }
}

/// All AVFoundation session changes, sample callbacks and writer access are serialized.
final class CaptureEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    enum Event {
        case ready(Int, FrameSize)
        case failed(Int, String)
        case locksFailed(Int, CameraLocks, String)
        case photo(Result<URL, Error>)
        case recording
        case movie(Result<URL, Error>)
    }

    let frames = FrameRelay()
    var onEvent: ((Event) -> Void)?
    private let queue = DispatchQueue(label: "linza.capture", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let photos = DispatchQueue(label: "linza.stills", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private var session: AVCaptureSession?
    private var video: AVCaptureVideoDataOutput?
    private var microphone: AVCaptureDeviceInput?
    private var audio: AVCaptureAudioDataOutput?
    private var errorToken: NSObjectProtocol?
    private var watchdog: DispatchSourceTimer?
    private var lastFrameTime = 0.0
    private var source: CIImage?
    private var frozen = false
    private var settings = ImageSettings()
    private var locks = CameraLocks()
    private var generation = 0
    private var movie: MovieWriter?

    private func send(_ event: Event) {
        DispatchQueue.main.async { self.onEvent?(event) }
    }

    func connect(_ camera: Camera, option: StreamOption, image: ImageSettings, generation: Int) {
        queue.async {
            self.tearDown()
            self.generation = generation
            self.settings = image
            do {
                let session = AVCaptureSession()
                let output = AVCaptureVideoDataOutput()
                try Self.configure(session: session, output: output, camera: camera, option: option)
                output.setSampleBufferDelegate(self, queue: self.queue)
                self.session = session
                self.video = output
                self.errorToken = NotificationCenter.default.addObserver(
                    forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil
                ) { [weak self] notification in
                    let message = (notification.userInfo?[AVCaptureSessionErrorKey] as? Error)?.localizedDescription
                    self?.queue.async { [weak self] in
                        guard let self, self.generation == generation, self.session != nil else { return }
                        self.fail(message ?? "The video stream was interrupted.")
                    }
                }
                session.startRunning()
                self.watchFrames(minimumInterval: option.duration.seconds)
            } catch {
                self.fail(error.localizedDescription)
            }
        }
    }

    static func configure(session: AVCaptureSession, output: AVCaptureVideoDataOutput,
                          camera: Camera, option: StreamOption) throws {
        let device = camera.device
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input) else { throw CameraError("Could not connect to the camera.") }
        session.addInput(input)
        guard session.canAddOutput(output) else { throw CameraError("The video stream is unavailable.") }
        session.addOutput(output)
        guard device.isConnected, device.formats.contains(option.format) else {
            throw CameraError("This camera format is no longer available.")
        }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = option.format
        if #available(macOS 15, *), device.isAutoVideoFrameRateEnabled { device.isAutoVideoFrameRateEnabled = false }
        if option.duration.isNumeric {
            device.activeVideoMinFrameDuration = option.duration
            device.activeVideoMaxFrameDuration = option.duration
        }
        if camera.canLockFocus { device.focusMode = .continuousAutoFocus }
        if camera.canLockExposure { device.exposureMode = .continuousAutoExposure }
        if camera.canLockWhiteBalance { device.whiteBalanceMode = .continuousAutoWhiteBalance }
        output.alwaysDiscardsLateVideoFrames = true
        let formats = output.availableVideoPixelFormatTypes
        let preferred = [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                         kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_32BGRA]
        if let pixelFormat = preferred.first(where: { formats.contains($0) }) {
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
                                    kCVPixelBufferWidthKey as String: option.size.width,
                                    kCVPixelBufferHeightKey as String: option.size.height]
        }
        if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
    }

    private func watchFrames(minimumInterval: Double) {
        lastFrameTime = ProcessInfo.processInfo.systemUptime
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 2, repeating: 2, leeway: .milliseconds(300))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            if ProcessInfo.processInfo.systemUptime - self.lastFrameTime > max(10, minimumInterval * 3) {
                self.fail("The camera stopped sending video. Check the connection or choose a different resolution.")
            }
        }
        watchdog = timer
        timer.resume()
    }

    private func fail(_ message: String) {
        send(.failed(generation, message))
        tearDown()
    }

    func disconnect() { queue.async { self.tearDown() } }

    private func tearDown() {
        watchdog?.cancel()
        watchdog = nil
        if let errorToken { NotificationCenter.default.removeObserver(errorToken) }
        errorToken = nil
        video?.setSampleBufferDelegate(nil, queue: nil)
        audio?.setSampleBufferDelegate(nil, queue: nil)
        if session?.isRunning == true { session?.stopRunning() }
        session = nil
        video = nil
        microphone = nil
        audio = nil
        finishMovie()
        source = nil
        frames.present(nil)
        locks = CameraLocks()
        frozen = false
    }

    func update(image: ImageSettings) {
        queue.async {
            self.settings = image
            if let source = self.source { self.frames.present(image.apply(to: source)) }
        }
    }

    func update(locks: CameraLocks, camera: Camera) {
        queue.async {
            guard self.session != nil else { return }
            do {
                try locks.apply(to: camera)
                self.locks = locks
            } catch {
                self.send(.locksFailed(self.generation, self.locks, error.localizedDescription))
            }
        }
    }

    func freeze(_ value: Bool) { queue.async { self.frozen = value } }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        do {
            if output === audio {
                try movie?.appendAudio(sample)
                return
            }
            guard output === video, let pixelBuffer = sample.imageBuffer else { return }
            lastFrameTime = ProcessInfo.processInfo.systemUptime
            guard !frozen else { return }
            let input = CIImage(cvPixelBuffer: pixelBuffer)
            if source?.extent.size != input.extent.size {
                send(.ready(generation, FrameSize(width: Int(input.extent.width), height: Int(input.extent.height))))
            }
            source = input
            let frame = settings.apply(to: input)
            frames.present(frame)
            if let movie {
                let started = movie.started
                try movie.appendVideo(frame, at: sample.presentationTimeStamp)
                if !started && movie.started { send(.recording) }
            }
        } catch {
            movie?.cancel()
            movie = nil
            removeMicrophone()
            send(.movie(.failure(error)))
        }
    }

    func takePhoto(_ output: OutputSettings) {
        queue.async {
            guard let frame = self.frames.image else {
                self.send(.photo(.failure(CameraError("No frame is available to save."))))
                return
            }
            self.photos.async {
                self.send(.photo(Result { try ImageOutput.photo(frame, settings: output) }))
            }
        }
    }

    func startMovie(_ output: OutputSettings) {
        queue.async {
            do {
                guard let session = self.session, let image = self.frames.image else {
                    throw CameraError("No video signal from the camera.")
                }
                let url = try output.destination(movie: true)
                if let id = output.microphoneID { try self.addMicrophone(id: id, session: session) }
                self.movie = try MovieWriter(url: url, size: image.extent.size, codec: output.codec,
                                             includeAudio: self.audio != nil)
            } catch {
                self.removeMicrophone()
                self.send(.movie(.failure(error)))
            }
        }
    }

    func stopMovie() { queue.async { self.finishMovie() } }

    private func finishMovie() {
        guard let movie else { return }
        self.movie = nil
        removeMicrophone()
        movie.finish { self.send(.movie($0)) }
    }

    private func addMicrophone(id: String, session: AVCaptureSession) throws {
        guard let device = AVCaptureDevice(uniqueID: id), device.isConnected,
              AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw CameraError("Cannot access the microphone. Choose another microphone or select No Audio.")
        }
        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureAudioDataOutput()
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input) else { throw CameraError("The microphone is unavailable.") }
        session.addInput(input)
        guard session.canAddOutput(output) else {
            session.removeInput(input)
            throw CameraError("Could not set up audio capture.")
        }
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: queue)
        microphone = input
        audio = output
    }

    private func removeMicrophone() {
        guard let session, let audio, let microphone else { return }
        audio.setSampleBufferDelegate(nil, queue: nil)
        session.beginConfiguration()
        session.removeOutput(audio)
        session.removeInput(microphone)
        session.commitConfiguration()
        self.microphone = nil
        self.audio = nil
    }
}
