import CoreImage
import Foundation

struct Adjustments: Equatable, Codable {
    var exposure = 0.0
    var contrast = 1.0
    var saturation = 1.0
    var warmth = 0.0
    var sharpness = 0.0

    func apply(to input: CIImage) -> CIImage {
        var image = input
        if exposure != 0 {
            image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: exposure])
        }
        if contrast != 1 || saturation != 1 {
            image = image.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: contrast, kCIInputSaturationKey: saturation
            ])
        }
        if warmth != 0 {
            image = image.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500 + 3000 * warmth, y: 0),
                "inputTargetNeutral": CIVector(x: 6500, y: 0)
            ])
        }
        if sharpness != 0 {
            image = image.clampedToExtent().applyingFilter("CISharpenLuminance", parameters: [
                kCIInputSharpnessKey: sharpness
            ]).cropped(to: input.extent)
        }
        return image
    }
}

struct ImageSettings: Equatable, Codable {
    var rotation = 0
    var mirrored = false
    var zoom = 1.0
    var pan = CGPoint.zero
    var adjustments = Adjustments()

    mutating func setZoom(_ newValue: Double) {
        let previous = zoom
        zoom = min(max(newValue, 1), 8)
        setPan(CGPoint(x: pan.x * zoom / previous, y: pan.y * zoom / previous))
    }

    // Fraction of the visible frame, independent of window and sensor size.
    mutating func setPan(_ newValue: CGPoint) {
        let limit = (zoom - 1) / 2
        pan = CGPoint(x: min(max(newValue.x, -limit), limit), y: min(max(newValue.y, -limit), limit))
    }

    mutating func rotate() {
        rotation = (rotation + 1) % 4
        pan = mirrored ? CGPoint(x: pan.y, y: -pan.x) : CGPoint(x: -pan.y, y: pan.x)
    }

    mutating func mirror() {
        mirrored.toggle()
        pan.x = -pan.x
    }

    /// One image graph for the viewfinder, a frozen still and MP4 encoding.
    func apply(to source: CIImage) -> CIImage {
        var image = adjustments.apply(to: source)
        switch rotation {
        case 1: image = image.oriented(.right)
        case 2: image = image.oriented(.down)
        case 3: image = image.oriented(.left)
        default: break
        }
        if mirrored { image = image.oriented(.upMirrored) }
        if zoom > 1 {
            let r = image.extent
            let tx = (1 - zoom) * r.midX + pan.x * r.width
            let ty = (1 - zoom) * r.midY - pan.y * r.height
            image = image.clampedToExtent().transformed(by: CGAffineTransform(
                a: zoom, b: 0, c: 0, d: zoom, tx: tx, ty: ty
            )).cropped(to: r)
        }
        return image
    }
}

enum ImageOutput {
    static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    static let context = CIContext(options: [.cacheIntermediates: false])

    static func photo(_ image: CIImage, settings: OutputSettings) throws -> URL {
        let url = try settings.destination(movie: false)
        switch settings.photo {
        case .jpeg:
            try context.writeJPEGRepresentation(of: image, to: url, colorSpace: colorSpace,
                options: [.init(rawValue: kCGImageDestinationLossyCompressionQuality as String): settings.quality])
        case .png:
            try context.writePNGRepresentation(of: image, to: url, format: .RGBA8, colorSpace: colorSpace)
        }
        return url
    }
}
