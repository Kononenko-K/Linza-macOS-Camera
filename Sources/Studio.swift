import SwiftUI
import AVFoundation

enum CameraPhase: Equatable {
    case searching, permission, denied, missing, connecting, live, off, failed(String)
}

enum CaptureMode: String, CaseIterable {
    case photo = "Photo", video = "Video"
    var symbol: String { self == .photo ? "camera.fill" : "video.fill" }
}

enum RecordingState: Equatable {
    case idle, starting, recording(Date), finishing
}

@MainActor
final class Studio: ObservableObject {
    let engine = CaptureEngine()
    @Published var phase: CameraPhase = .searching
    @Published var cameras: [Camera] = []
    @Published var microphones: [AVCaptureDevice] = []
    @Published var cameraID = UserDefaults.standard.string(forKey: "lastCamera")
    @Published var profile = CameraProfile() {
        didSet {
            if let cameraID { profile.save(id: cameraID) }
            if profile.image != oldValue.image { engine.update(image: profile.image) }
        }
    }
    @Published var output = OutputSettings.load() { didSet { output.save() } }
    @Published var locks = CameraLocks()
    @Published var actualSize: FrameSize?
    @Published var guide = Guide.none
    @Published var frozen = false
    @Published var mode = CaptureMode.photo
    @Published var timerDelay = 0
    @Published var countdown: Int?
    @Published var recording = RecordingState.idle
    @Published var showingSettings = false
    @Published var showingGallery = false
    @Published var recent: [URL] = []
    @Published var savingPhoto = false
    @Published var notice: String?
    @Published var alert: String?
    @Published var micDenied = false
    @Published var flash = false

    private var started = false
    private var generation = 0
    private var scanID = 0
    private var galleryID = 0
    private var noticeTask: Task<Void, Never>?
    private var timerTask: Task<Void, Never>?
    private var waitingToQuit = false
    private var auth: AVAuthorizationStatus = .notDetermined
    private let discovery = DispatchQueue(label: "linza.discovery", qos: .userInitiated)

    var camera: Camera? { cameras.first { $0.id == cameraID } }
    var option: StreamOption? { camera?.option(for: profile) }
    var rates: [StreamOption] {
        let size = option?.size
        return camera?.options.filter { $0.size == size } ?? []
    }
    var imageSize: FrameSize {
        let size = actualSize ?? option?.size ?? FrameSize(width: 1920, height: 1080)
        return profile.image.rotation % 2 == 0 ? size : size.rotated
    }
    var live: Bool { phase == .live }
    var busy: Bool { recording != .idle || countdown != nil }
    var shutterEnabled: Bool {
        live && recording != .finishing && (mode == .photo ? !savingPhoto : !frozen)
    }
    var shutterTitle: String {
        if countdown != nil { return "Cancel Timer" }
        if mode == .photo { return "Take Photo" }
        return recording == .idle ? "Start Recording" : "Stop Recording"
    }
    var zoomTitle: String {
        profile.image.zoom.formatted(.number.precision(.fractionLength(0...1))) + "×"
    }
    var microphoneName: String {
        guard let id = output.microphoneID else { return "No Audio" }
        return microphones.first(where: { $0.uniqueID == id })?.localizedName ?? "Unavailable"
    }

    func start() {
        guard !started else { return }
        started = true
        engine.onEvent = { [weak self] event in self?.receive(event) }
        refresh(restart: true)
        reloadGallery()
    }

    func refresh(restart: Bool = false) {
        guard started, !waitingToQuit else { return }
        scanID += 1
        let currentScan = scanID
        discovery.async {
            let devices = Camera.discover()
            let audio = Camera.microphones()
            DispatchQueue.main.async {
                guard currentScan == self.scanID, !self.waitingToQuit else { return }
                self.updateDevices(devices, audio: audio, restart: restart)
            }
        }
    }

    private func updateDevices(_ devices: [Camera], audio: [AVCaptureDevice], restart: Bool) {
        let knownIDs = Set(cameras.map(\.id))
        let previous = camera
        let previousAuth = auth
        auth = AVCaptureDevice.authorizationStatus(for: .video)
        cameras = devices
        microphones = audio
        if let mic = output.microphoneID, !audio.contains(where: { $0.uniqueID == mic }) {
            if recording != .idle {
                endRecording()
                alert = "Recording stopped because the microphone disconnected."
            }
            output.microphoneID = nil
        }
        if cameraID == nil { cameraID = devices.first?.id }
        if previous?.id != cameraID, let cameraID { profile = .load(id: cameraID) }
        if phase == .off && !restart { return }
        if auth != .authorized {
            resetStream()
            phase = auth == .notDetermined ? .permission : .denied
            return
        }
        guard camera != nil else {
            resetStream()
            phase = .missing
            return
        }
        if restart || previous == nil || previous?.device.isConnected == false || previousAuth != auth || phase == .searching {
            connect()
        } else if let newCamera = devices.first(where: { $0.isExternal && !knownIDs.contains($0.id) }) {
            showNotice("Camera connected: \(newCamera.name)")
        }
    }

    func requestAccess() {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] _ in
            DispatchQueue.main.async { self?.refresh(restart: true) }
        }
    }

    func openPrivacy(_ type: AVMediaType) {
        let name = type == .audio ? "Microphone" : "Camera"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(name)") {
            NSWorkspace.shared.open(url)
        }
    }

    func chooseMicrophone(_ id: String?) {
        guard !busy else { return }
        guard let id else { output.microphoneID = nil; return }
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            DispatchQueue.main.async {
                if granted { self?.output.microphoneID = id }
                else { self?.micDenied = true }
            }
        }
    }

    func selectCamera(_ id: String) {
        guard !busy, cameras.contains(where: { $0.id == id }) else { return }
        cameraID = id
        profile = .load(id: id)
        connect()
    }

    func nextCamera() {
        guard let first = cameras.first else { return }
        guard let index = cameras.firstIndex(where: { $0.id == cameraID }) else { selectCamera(first.id); return }
        selectCamera(cameras[(index + 1) % cameras.count].id)
    }

    func selectSize(_ size: FrameSize) {
        guard !busy, option?.size != size else { return }
        profile.size = size
        profile.image.pan = .zero
        if phase != .off { connect() }
    }

    func selectRate(_ rate: Double) {
        guard !busy, option?.rate != rate else { return }
        profile.rate = rate
        if phase != .off { connect() }
    }

    private func connect() {
        guard auth == .authorized, let camera, !waitingToQuit else { return }
        resetStream()
        guard let option else {
            phase = .failed("The camera reported no supported video formats.")
            return
        }
        UserDefaults.standard.set(camera.id, forKey: "lastCamera")
        profile.size = option.size
        phase = .connecting
        engine.connect(camera, option: option, image: profile.image, generation: generation)
    }

    private func resetStream() {
        generation += 1
        cancelTimer()
        endRecording()
        engine.disconnect()
        actualSize = nil
        frozen = false
        locks = CameraLocks()
    }

    func turnOff() {
        guard !busy else { return }
        resetStream()
        phase = .off
    }

    func setLock(_ key: WritableKeyPath<CameraLocks, Bool>, enabled: Bool) {
        guard live, let camera else { return }
        locks[keyPath: key] = enabled
        engine.update(locks: locks, camera: camera)
    }

    func toggleFreeze() {
        guard live, !busy else { return }
        frozen.toggle()
        if frozen { mode = .photo }
        engine.freeze(frozen)
    }

    func toggleGuide() {
        let items = Guide.allCases
        guide = items[((items.firstIndex(of: guide) ?? 0) + 1) % items.count]
    }

    func rotate() {
        guard live, !busy else { return }
        profile.image.rotate()
    }

    func mirror() {
        guard live else { return }
        profile.image.mirror()
    }

    func zoom(_ factor: Double) {
        guard live else { return }
        profile.image.setZoom(factor)
    }

    func zoomStep(_ direction: Int) {
        let stops = [1.0, 1.25, 1.5, 2, 3, 4, 6, 8]
        let z = profile.image.zoom
        if direction > 0 { zoom(stops.first { $0 > z + 0.001 } ?? 8) }
        else { zoom(stops.last { $0 < z - 0.001 } ?? 1) }
    }

    func setMode(_ newMode: CaptureMode) {
        guard !busy else { return }
        if frozen && newMode == .video { toggleFreeze() }
        mode = newMode
    }

    func shutter() {
        guard shutterEnabled else { return }
        if countdown != nil { cancelTimer(); return }
        if recording != .idle { endRecording(); return }
        if mode == .photo {
            guard timerDelay > 0, !frozen else { saveFrame(); return }
            countdown = timerDelay
            timerTask = Task { [weak self] in
                while let count = self?.countdown {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    if count <= 1 {
                        self?.countdown = nil
                        self?.saveFrame()
                        return
                    }
                    self?.countdown = count - 1
                }
            }
        } else {
            if output.microphoneID != nil, AVCaptureDevice.authorizationStatus(for: .audio) != .authorized {
                micDenied = true
                return
            }
            recording = .starting
            engine.startMovie(output)
        }
    }

    func cancelTimer() {
        timerTask?.cancel()
        timerTask = nil
        countdown = nil
    }

    func saveFrame() {
        guard live, !savingPhoto, countdown == nil else { return }
        savingPhoto = true
        engine.takePhoto(output)
        flash = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.045) {
            withAnimation(.easeOut(duration: 0.23)) { self.flash = false }
        }
    }

    private func endRecording() {
        guard recording != .idle, recording != .finishing else { return }
        recording = .finishing
        engine.stopMovie()
    }

    private func receive(_ event: CaptureEngine.Event) {
        switch event {
        case .ready(let id, let size):
            guard id == generation else { return }
            actualSize = size
            phase = .live
            if size != option?.size { showNotice("Actual camera resolution: \(size.title)") }
        case .failed(let id, let message):
            guard id == generation else { return }
            cancelTimer()
            endRecording()
            frozen = false
            phase = .failed(message)
        case .locksFailed(let id, let old, let message):
            guard id == generation else { return }
            locks = old
            alert = message
        case .recording:
            if recording == .starting { recording = .recording(Date()) }
        case .photo(let result):
            savingPhoto = false
            finished(result, message: "Photo saved")
        case .movie(let result):
            recording = .idle
            finished(result, message: "Video saved")
        }
    }

    private func finished(_ result: Result<URL, Error>, message: String) {
        switch result {
        case .success(let url):
            if url.deletingLastPathComponent().standardizedFileURL == output.directory.standardizedFileURL {
                galleryID += 1
                recent = Array(([url] + recent.filter { $0 != url }).prefix(60))
            }
            showNotice(message)
        case .failure(let error):
            if waitingToQuit {
                let panel = NSAlert(error: error)
                panel.runModal()
            } else { alert = error.localizedDescription }
        }
        if waitingToQuit && recording == .idle && !savingPhoto {
            NSApp.reply(toApplicationShouldTerminate: true)
        }
    }

    func prepareToQuit() -> NSApplication.TerminateReply {
        waitingToQuit = true
        resetStream()
        return savingPhoto || recording != .idle ? .terminateLater : .terminateNow
    }

    func showNotice(_ title: String) {
        noticeTask?.cancel()
        notice = title
        noticeTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            self?.notice = nil
        }
    }

    func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = output.directory
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            output.directory = url
            recent = []
            reloadGallery()
        }
    }

    func openDirectory() {
        do {
            try output.prepareDirectory()
            NSWorkspace.shared.open(output.directory)
        } catch { alert = error.localizedDescription }
    }

    func reloadGallery() {
        galleryID += 1
        let id = galleryID, directory = output.directory
        DispatchQueue.global(qos: .utility).async {
            let files = (try? FileManager.default.contentsOfDirectory(at: directory,
                includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
            let recent = files.filter {
                $0.lastPathComponent.hasPrefix(OutputSettings.capturePrefix) && ["jpg", "png", "mp4"].contains($0.pathExtension)
            }.sorted { $0.lastPathComponent > $1.lastPathComponent }.prefix(60)
            DispatchQueue.main.async {
                if self.galleryID == id { self.recent = Array(recent) }
            }
        }
    }
}
