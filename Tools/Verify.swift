import AppKit
import AVFoundation

@main
struct Verify {
    static func main() async throws {
        // Only inspect modes. No camera or microphone session is started here.
        let cameras = Camera.discover()
        for camera in cameras {
            print(camera.name, camera.sizes.map(\.title))
            for option in camera.options where option.duration.isNumeric {
                precondition(option.format.videoSupportedFrameRateRanges.contains {
                    option.duration >= $0.minFrameDuration && option.duration <= $0.maxFrameDuration
                })
            }
        }
        let root = URL(fileURLWithPath: ".build/check-" + UUID().uuidString, isDirectory: true)
        var output = OutputSettings()
        output.directory = root
        let input = CIImage(color: CIColor.red).cropped(to: CGRect(x: 0, y: 120, width: 320, height: 120))
            .composited(over: CIImage(color: CIColor.blue).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 240)))
        var settings = ImageSettings()
        settings.rotate()
        settings.mirror()
        settings.setZoom(2)
        settings.setPan(CGPoint(x: -50, y: 120))
        precondition(settings.pan == CGPoint(x: -0.5, y: 0.5))
        settings.setZoom(1)
        let frame = settings.apply(to: input)
        precondition(frame.extent == CGRect(x: 0, y: 0, width: 240, height: 320))
        let processed = Adjustments(exposure: 1.0, contrast: 0.7, saturation: 0.2, warmth: 0.8, sharpness: 0.5).apply(to: frame)
        precondition(ImageOutput.context.createCGImage(processed, from: processed.extent) != nil)
        for format in PhotoFormat.allCases {
            output.photo = format
            let file = try ImageOutput.photo(frame, settings: output)
            let photo = NSBitmapImageRep(data: try Data(contentsOf: file))!
            checkColors(photo)
            print("OK", format.rawValue)
        }
        for codec in MovieCodec.allCases {
            let file = try output.destination(movie: true)
            let withAudio = codec == .h264
            let movie = try MovieWriter(url: file, size: frame.extent.size, codec: codec, includeAudio: withAudio)
            for i in 0..<24 {
                let stamp = CMTime(value: Int64(i + 240), timescale: 24)
                try movie.appendVideo(frame, at: stamp)
                if withAudio { try movie.appendAudio(silence(at: stamp)) }
                try await Task.sleep(for: .milliseconds(16))
            }
            _ = try await withCheckedThrowingContinuation { continuation in
                movie.finish { continuation.resume(with: $0) }
            } as URL
            let asset = AVURLAsset(url: file)
            let duration = try await asset.load(.duration)
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            precondition(audioTracks.count == (withAudio ? 1 : 0))
            precondition(abs(duration.seconds - 1) < 0.05)
            let generator = AVAssetImageGenerator(asset: asset)
            let result = try await generator.image(at: .zero)
            checkColors(NSBitmapImageRep(cgImage: result.image))
            print("OK", codec.rawValue, duration.seconds, "s, audio tracks:", audioTracks.count)
        }
        try FileManager.default.removeItem(at: root)
    }

    static func checkColors(_ image: NSBitmapImageRep) {
        precondition(image.pixelsWide == 240 && image.pixelsHigh == 320)
        precondition(image.colorAt(x: 10, y: 10)!.usingColorSpace(.sRGB)!.redComponent > 0.8)
        precondition(image.colorAt(x: 210, y: 10)!.usingColorSpace(.sRGB)!.blueComponent > 0.8)
    }

    static func silence(at time: CMTime) throws -> CMSampleBuffer {
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48000, channels: 1, interleaved: true)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2000)!
        buffer.frameLength = 2000
        memset(buffer.int16ChannelData![0], 0, 4000)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48000),
                                        presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        let result = CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false,
            makeDataReadyCallback: nil, refcon: nil, formatDescription: format.formatDescription,
            sampleCount: 2000, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample)
        guard result == noErr, let sample else { throw CameraError("Could not create audio sample: \(result)") }
        let status = CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault, flags: 0, bufferList: buffer.audioBufferList)
        precondition(status == noErr)
        CMSampleBufferSetDataReady(sample)
        return sample
    }
}
