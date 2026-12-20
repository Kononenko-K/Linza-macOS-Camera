import AVFoundation
import CoreImage

/// Called only on the capture queue. Audio and video share the capture session's clock.
final class MovieWriter {
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let audio: AVAssetWriterInput?
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let size: CGSize
    private var start: CMTime?
    private var lastTime: CMTime?
    private var lastDuration: CMTime = CMTime(value: 1, timescale: 30)
    var started: Bool { start != nil }

    init(url: URL, size: CGSize, codec: MovieCodec, includeAudio: Bool) throws {
        self.size = size
        let w = Int(size.width), h = Int(size.height)
        let format: AVVideoCodecType = codec == .h264 ? .h264 : .hevc
        let settings: [String: Any] = [
            AVVideoCodecKey: format, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(1_000_000, w * h * (codec == .h264 ? 6 : 4)),
                AVVideoAllowFrameReorderingKey: false
            ]
        ]
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else {
            throw CameraError("\(codec.rawValue) does not support this resolution.")
        }
        video = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        video.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            kCVPixelBufferMetalCompatibilityKey as String: true
        ])
        guard writer.canAdd(video) else { throw CameraError("Could not create the video track.") }
        writer.add(video)
        if includeAudio {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000,
                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128000
            ])
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { throw CameraError("Could not create the audio track.") }
            writer.add(input)
            audio = input
        } else {
            audio = nil
        }
        guard writer.startWriting() else {
            throw writer.error ?? CameraError("Could not start recording. Check the video codec and capture folder.")
        }
    }

    func appendVideo(_ image: CIImage, at time: CMTime) throws {
        guard image.extent.size == size else { throw CameraError("The frame size changed during recording.") }
        guard writer.status == .writing else { throw writer.error ?? CameraError("Recording was interrupted.") }
        guard time.isNumeric, video.isReadyForMoreMediaData else { return }
        if let lastTime, lastTime >= time { return }
        if start == nil { writer.startSession(atSourceTime: time) }
        var pixelBuffer: CVPixelBuffer?
        guard let pool = adaptor.pixelBufferPool,
              CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer) == kCVReturnSuccess,
              let pixelBuffer else { throw CameraError("Not enough memory to process the video frame.") }
        ImageOutput.context.render(image, to: pixelBuffer, bounds: image.extent, colorSpace: ImageOutput.colorSpace)
        guard adaptor.append(pixelBuffer, withPresentationTime: time) else {
            throw writer.error ?? CameraError("Could not encode video. Try a different resolution or codec.")
        }
        if start == nil { start = time }
        if let lastTime { lastDuration = time - lastTime }
        lastTime = time
    }

    func appendAudio(_ buffer: CMSampleBuffer) throws {
        guard let audio, let start, buffer.presentationTimeStamp >= start,
              writer.status == .writing, audio.isReadyForMoreMediaData else { return }
        guard audio.append(buffer) else { throw writer.error ?? CameraError("Could not record audio.") }
    }

    func finish(_ completion: @escaping (Result<URL, Error>) -> Void) {
        guard let lastTime, writer.status == .writing else {
            let error = writer.error ?? CameraError("The camera did not send any frames to record.")
            cancel()
            completion(.failure(error))
            return
        }
        writer.endSession(atSourceTime: lastTime + lastDuration)
        video.markAsFinished()
        audio?.markAsFinished()
        writer.finishWriting { [writer] in
            if writer.status == .completed {
                completion(.success(writer.outputURL))
            } else {
                completion(.failure(writer.error ?? CameraError("Could not save the video.")))
            }
        }
    }

    func cancel() {
        if writer.status == .writing { writer.cancelWriting() }
    }
}
