import AVFoundation

struct FrameSize: Hashable, Codable {
    let width: Int
    let height: Int

    var title: String { "\(width) × \(height)" }
    var area: Int { width * height }
    var aspect: CGFloat { CGFloat(width) / CGFloat(height) }
    var rotated: Self { Self(width: height, height: width) }
}

/// A choice always names a specific device format AND a legal frame duration.
/// Several USB formats may have the same dimensions but disjoint frame rates.
struct StreamOption {
    let size: FrameSize
    let rate: Double
    let format: AVCaptureDevice.Format
    let duration: CMTime

    var rateTitle: String {
        rate == 0 ? "Auto" : rate.formatted(.number.precision(.fractionLength(0...3))) + " FPS"
    }

    static func choices(for device: AVCaptureDevice) -> [Self] {
        var choices: [Self] = []
        let standardRates = [1, 2, 5, 10, 12, 15, 20, 24, 25, 30, 48, 50, 60, 90, 100, 120, 144, 240]
        for format in device.formats where format.mediaType == .video {
            let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let size = FrameSize(width: Int(d.width), height: Int(d.height))
            guard size.area > 0 else { continue }
            func add(_ duration: CMTime) {
                let rate = duration.isNumeric && duration.seconds > 0
                    ? (1000 / duration.seconds).rounded() / 1000 : 0
                if !choices.contains(where: { $0.size == size && $0.rate == rate }) {
                    choices.append(Self(size: size, rate: rate, format: format, duration: duration))
                }
            }
            if format.videoSupportedFrameRateRanges.isEmpty { add(.invalid) }
            for range in format.videoSupportedFrameRateRanges {
                // Preserve the driver's exact endpoints, e.g. 1001/30000, not 1/30.
                add(range.minFrameDuration)
                add(range.maxFrameDuration)
                for rate in standardRates {
                    let t = CMTime(value: 1, timescale: CMTimeScale(rate))
                    if t > range.minFrameDuration && t < range.maxFrameDuration { add(t) }
                }
            }
        }
        return choices.sorted {
            if $0.size.area != $1.size.area { return $0.size.area > $1.size.area }
            if $0.size.width != $1.size.width { return $0.size.width > $1.size.width }
            return $0.rate > $1.rate
        }
    }
}

struct Camera: Identifiable {
    let device: AVCaptureDevice
    let options: [StreamOption]
    let sizes: [FrameSize]

    var id: String { device.uniqueID }
    var name: String { device.localizedName }
    var isExternal: Bool { device.deviceType == .external }
    var canLockFocus: Bool { device.isFocusModeSupported(.locked) && device.isFocusModeSupported(.continuousAutoFocus) }
    var canLockExposure: Bool { device.isExposureModeSupported(.locked) && device.isExposureModeSupported(.continuousAutoExposure) }
    var canLockWhiteBalance: Bool { device.isWhiteBalanceModeSupported(.locked) && device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) }

    init(_ device: AVCaptureDevice) {
        self.device = device
        options = StreamOption.choices(for: device)
        var seen = Set<FrameSize>()
        sizes = options.map(\.size).filter { seen.insert($0).inserted }
    }

    func option(for profile: CameraProfile) -> StreamOption? {
        let hd = FrameSize(width: 1920, height: 1080)
        let preferred = profile.size.flatMap { sizes.contains($0) ? $0 : nil }
        let size = preferred ?? (sizes.contains(hd) ? hd : sizes.first(where: { $0.area <= hd.area }) ?? sizes.last)
        return options.filter { $0.size == size }.min { abs($0.rate - profile.rate) < abs($1.rate - profile.rate) }
    }

    static func discover() -> [Camera] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera, .deskViewCamera],
            mediaType: .video, position: .unspecified
        ).devices.filter(\.isConnected).map(Camera.init)
    }

    static func microphones() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio,
                                         position: .unspecified).devices.filter(\.isConnected)
    }
}

struct CameraLocks: Equatable {
    var focus = false
    var exposure = false
    var whiteBalance = false

    func apply(to camera: Camera) throws {
        let device = camera.device
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if camera.canLockFocus { device.focusMode = focus ? .locked : .continuousAutoFocus }
        if camera.canLockExposure { device.exposureMode = exposure ? .locked : .continuousAutoExposure }
        if camera.canLockWhiteBalance { device.whiteBalanceMode = whiteBalance ? .locked : .continuousAutoWhiteBalance }
    }
}

struct CameraProfile: Codable, Equatable {
    var size: FrameSize?
    var rate: Double = 30
    var image = ImageSettings()

    static func load(id: String) -> Self {
        guard let data = UserDefaults.standard.data(forKey: "camera.\(id)"),
              let value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return value
    }

    func save(id: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "camera.\(id)")
    }
}

enum Guide: String, CaseIterable, Identifiable {
    case none = "None", thirds = "Rule of Thirds", center = "Crosshair", grid = "8 × 8 Grid"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .none, .thirds: "grid"
        case .center: "scope"
        case .grid: "rectangle.grid.3x2"
        }
    }
}

enum PhotoFormat: String, Codable, CaseIterable { case jpeg = "JPEG", png = "PNG" }
enum MovieCodec: String, Codable, CaseIterable { case h264 = "H.264", hevc = "HEVC" }

struct OutputSettings: Codable {
    static let capturePrefix = "Linza "
    var photo: PhotoFormat = .jpeg
    var quality: Double = 0.95
    var codec: MovieCodec = .h264
    var microphoneID: String?
    var directory: URL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Linza", isDirectory: true)

    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: "output"),
              let value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return value
    }

    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "output") }

    func prepareDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func destination(movie: Bool) throws -> URL {
        try prepareDirectory()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss.SSS"
        let name = Self.capturePrefix + formatter.string(from: Date())
        let ext = movie ? "mp4" : (photo == .jpeg ? "jpg" : "png")
        var url = directory.appendingPathComponent(name).appendingPathExtension(ext)
        if FileManager.default.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent(name + " " + UUID().uuidString.prefix(6)).appendingPathExtension(ext)
        }
        return url
    }
}

struct CameraError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
