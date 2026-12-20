import SwiftUI
import MetalKit
import CoreImage

/// Drawing is driven by camera frames, not a 120 Hz display refresh loop.
private final class MetalCanvas: MTKView {
    let frames: FrameRelay
    let commands: MTLCommandQueue
    let context: CIContext

    init(frames: FrameRelay, commands: MTLCommandQueue) {
        self.frames = frames
        self.commands = commands
        context = CIContext(mtlCommandQueue: commands, options: [.cacheIntermediates: false])
        super.init(frame: .zero, device: commands.device)
        framebufferOnly = false
        isPaused = true
        enableSetNeedsDisplay = true
        autoResizeDrawable = true
        colorPixelFormat = .bgra8Unorm
        colorspace = ImageOutput.colorSpace
        frames.onDisplay = { [weak self] in self?.needsDisplay = true }
    }

    required init(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard let frame = frames.image, let buffer = commands.makeCommandBuffer(),
              let drawable = currentDrawable else { return }
        let w = CGFloat(drawable.texture.width), h = CGFloat(drawable.texture.height)
        let image = frame.clampedToExtent().transformed(by: CGAffineTransform(
            scaleX: w / frame.extent.width, y: h / frame.extent.height
        )).cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
        let destination = CIRenderDestination(mtlTexture: drawable.texture, commandBuffer: buffer)
        destination.isFlipped = true
        destination.colorSpace = ImageOutput.colorSpace
        do {
            _ = try context.startTask(toRender: image, to: destination)
            buffer.present(drawable)
            buffer.commit()
        } catch { NSLog("Could not display frame: %@", error.localizedDescription) }
    }
}

private struct VideoCanvas: NSViewRepresentable {
    let frames: FrameRelay

    func makeNSView(context: Context) -> NSView {
        if let queue = MTLCreateSystemDefaultDevice()?.makeCommandQueue() {
            return MetalCanvas(frames: frames, commands: queue)
        }
        let view = NSView()
        view.wantsLayer = true
        let refresh = { [weak frames, weak view] in
            guard let image = frames?.image else { return }
            view?.layer?.contents = ImageOutput.context.createCGImage(image, from: image.extent)
        }
        frames.onDisplay = refresh
        refresh()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private struct GuideLines: View {
    let guide: Guide

    var body: some View {
        Canvas { canvas, size in
            let n = guide == .thirds ? 3 : (guide == .center ? 2 : 8)
            var path = Path()
            for i in 1..<n {
                let f = CGFloat(i) / CGFloat(n)
                path.move(to: CGPoint(x: f * size.width, y: 0))
                path.addLine(to: CGPoint(x: f * size.width, y: size.height))
                path.move(to: CGPoint(x: 0, y: f * size.height))
                path.addLine(to: CGPoint(x: size.width, y: f * size.height))
            }
            if guide == .center {
                path.addEllipse(in: CGRect(x: size.width / 2 - 12, y: size.height / 2 - 12, width: 24, height: 24))
            }
            canvas.stroke(path, with: .color(.black.opacity(0.35)), lineWidth: 1.8)
            canvas.stroke(path, with: .color(.white.opacity(0.8)), lineWidth: 0.8)
        }
        .allowsHitTesting(false)
    }
}

private struct LiveFrame: View {
    @ObservedObject var studio: Studio
    @State private var initialPan: CGPoint?
    @State private var initialZoom: Double?

    var body: some View {
        GeometryReader { proxy in
            VideoCanvas(frames: studio.engine.frames)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .overlay {
                    if studio.guide != .none { GuideLines(guide: studio.guide) }
                }
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { studio.zoom(studio.profile.image.zoom > 1 ? 1 : 2) }
                .gesture(DragGesture(minimumDistance: 1).onChanged { value in
                    guard studio.profile.image.zoom > 1 else { return }
                    let pan = initialPan ?? studio.profile.image.pan
                    initialPan = pan
                    studio.profile.image.setPan(CGPoint(
                        x: pan.x + value.translation.width / max(proxy.size.width, 1),
                        y: pan.y + value.translation.height / max(proxy.size.height, 1)))
                }.onEnded { _ in initialPan = nil })
                .simultaneousGesture(MagnifyGesture().onChanged { value in
                    let zoom = initialZoom ?? studio.profile.image.zoom
                    initialZoom = zoom
                    studio.zoom(zoom * value.magnification)
                }.onEnded { _ in initialZoom = nil })
                .accessibilityLabel("Camera preview")
        }
        .aspectRatio(studio.imageSize.aspect, contentMode: .fit)
    }
}

struct Viewfinder: View {
    @ObservedObject var studio: Studio

    var body: some View {
        ZStack {
            Color.black
            if studio.live {
                LiveFrame(studio: studio)
                Color.white.opacity(studio.flash ? 0.6 : 0).allowsHitTesting(false)
            } else {
                CameraPrompt(studio: studio)
            }
            if let count = studio.countdown {
                Text("\(count)").font(.system(size: 88, weight: .semibold, design: .rounded))
                    .shadow(color: .black.opacity(0.55), radius: 8)
                    .contentTransition(.numericText(countsDown: true))
            }
        }
        .overlay(alignment: .top) {
            Group {
                if studio.frozen {
                    Button(action: studio.toggleFreeze) {
                        Label("Resume", systemImage: "play.fill").badgeStyle(color: .mintAccent)
                    }.buttonStyle(.plain).help("Resume live preview")
                } else if case .recording(let start) = studio.recording {
                    TimelineView(.periodic(from: start, by: 1)) { context in
                        let time = max(0, Int(context.date.timeIntervalSince(start)))
                        HStack(spacing: 7) {
                            Circle().fill(Color.recordRed).frame(width: 8, height: 8)
                            Text(String(format: "%02d:%02d:%02d", time / 3600, time / 60 % 60, time % 60))
                                .monospacedDigit()
                        }.badgeStyle()
                    }
                } else if studio.recording == .finishing {
                    Text("Saving video…").badgeStyle()
                } else if studio.recording == .starting {
                    Text("Starting recording…").badgeStyle()
                }
            }.padding(.top, 16)
        }
        .overlay(alignment: .bottom) {
            if let notice = studio.notice {
                Label(notice, systemImage: "checkmark.circle.fill").badgeStyle()
                    .padding(16).transition(.opacity.combined(with: .offset(y: 8)))
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.18), value: studio.notice)
        .clipped()
    }
}

private extension View {
    func badgeStyle(color: Color = .white) -> some View {
        font(.system(size: 13, weight: .semibold))
            .foregroundStyle(color).padding(.horizontal, 14).padding(.vertical, 8)
            .background(.black.opacity(0.65), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.16)))
    }
}

private struct CameraPrompt: View {
    @ObservedObject var studio: Studio

    var body: some View {
        ZStack {
            RadialGradient(colors: [Color(red: 0.09, green: 0.14, blue: 0.15), Color(red: 0.05, green: 0.06, blue: 0.07)],
                           center: UnitPoint(x: 0.5, y: 0.4), startRadius: 0, endRadius: 395)
            switch studio.phase {
            case .permission:
                prompt("Camera Access", "Allow Linza to use your camera to take photos and record videos.",
                       "Allow Camera Access", action: studio.requestAccess)
            case .denied:
                prompt("Camera Access Denied", "In System Settings, go to Privacy & Security → Camera and turn on access for Linza.",
                       "Open System Settings") { studio.openPrivacy(.video) }
            case .missing:
                prompt("No Camera Connected", studio.cameras.isEmpty ? "Connect a camera to get started." :
                    "Reconnect your last camera or choose another one from the menu at the top left.",
                       "Refresh Camera List") { studio.refresh(restart: true) }
            case .off:
                prompt("Camera Off", "", "Turn Camera On") { studio.refresh(restart: true) }
            case .failed(let reason):
                prompt("No Video Signal", reason, "Try Again") { studio.refresh(restart: true) }
            case .connecting, .searching:
                VStack(spacing: 16) {
                    ProgressView().controlSize(.regular)
                    Text(studio.phase == .connecting ? "Connecting to camera…" : "Looking for cameras…").foregroundStyle(.secondary)
                }
            case .live: EmptyView()
            }
        }
    }

    private func prompt(_ title: String, _ detail: String, _ button: String, action: @escaping () -> Void) -> some View {
        ViewThatFits(in: .vertical) {
            content(title, detail, button, compact: false, action: action)
            content(title, detail, button, compact: true, action: action)
        }
        .padding(18)
    }

    private func content(_ title: String, _ detail: String, _ button: String, compact: Bool,
                         action: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            if !compact {
                if let lens = Bundle.main.image(forResource: "Lens") {
                    Image(nsImage: lens).resizable().frame(width: 114, height: 114)
                        .shadow(color: .black.opacity(0.34), radius: 12, y: 6).padding(.bottom, 20)
                } else {
                    Image(systemName: "camera.aperture").font(.system(size: 68)).foregroundStyle(Color.mintAccent).padding(.bottom, 20)
                }
            }
            Text(title).font(.system(size: 23, weight: .semibold))
            if !detail.isEmpty {
                Text(detail).font(.system(size: 14)).foregroundStyle(Color.subdued)
                    .lineSpacing(3).multilineTextAlignment(.center).frame(maxWidth: 354).padding(.top, 9)
            }
            Button(action: action) {
                Text(button).font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color(red: 0.02, green: 0.12, blue: 0.12))
                    .padding(.horizontal, 22).frame(height: 37)
                    .background(Color.mintAccent, in: RoundedRectangle(cornerRadius: 11))
            }.buttonStyle(.plain).padding(.top, 23)
        }.fixedSize(horizontal: false, vertical: true)
    }
}
