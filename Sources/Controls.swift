import SwiftUI

extension Color {
    static let linzaAccent = Color(red: 0.74, green: 0.67, blue: 1)
    static let recordRed = Color(red: 1, green: 0.28, blue: 0.32)
    static let bar = Color(red: 0.12, green: 0.115, blue: 0.15)
    static let subdued = Color(red: 0.72, green: 0.71, blue: 0.77)
    static let edge = Color.white.opacity(0.09)
}

extension View {
    func groupBackground(_ active: Bool = false) -> some View {
        background(active ? Color.linzaAccent.opacity(0.14) : Color.white.opacity(0.055),
                   in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(active ? Color.linzaAccent.opacity(0.19) : .white.opacity(0.07)))
    }

    func compactMenu() -> some View {
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
    }
}

struct IconLabel: View {
    let name: String
    var active = false
    var size: CGFloat = 16
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Image(systemName: name).font(.system(size: size, weight: .medium))
            .foregroundStyle(active ? Color.linzaAccent : .white.opacity(0.89))
            .frame(width: 34, height: 33)
            .background(active ? Color.linzaAccent.opacity(0.14) : .white.opacity(hovered && enabled ? 0.09 : 0),
                        in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle()).onHover { hovered = $0 }
    }
}

struct ToolButton: View {
    let symbol: String
    let title: String
    var active = false
    var size: CGFloat = 16
    let action: () -> Void

    var body: some View {
        Button(action: action) { IconLabel(name: symbol, active: active, size: size) }
            .buttonStyle(.plain).help(title).accessibilityLabel(title)
    }
}

private struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.subdued)
    }
}

struct CameraMenu: View {
    @ObservedObject var studio: Studio

    var body: some View {
        Menu {
            if studio.cameras.isEmpty { Text("No Cameras Available") }
            ForEach(studio.cameras) { camera in
                Button {
                    studio.selectCamera(camera.id)
                } label: {
                    if camera.id == studio.cameraID {
                        Label(camera.name, systemImage: "checkmark")
                    } else { Text(camera.name) }
                }
            }
            Divider()
            Button("Refresh Camera List") { studio.refresh() }
            if studio.live { Button("Turn Camera Off", action: studio.turnOff) }
            if studio.phase == .off { Button("Turn Camera On") { studio.refresh(restart: true) } }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "web.camera.fill").font(.system(size: 16))
                    .foregroundStyle(studio.live ? Color.linzaAccent : Color.subdued)
                Text(studio.camera?.name ?? "Select Camera")
                    .lineLimit(1).font(.system(size: 13, weight: .medium))
                    .truncationMode(.middle)
                Chevron()
            }.padding(.horizontal, 12).frame(height: 33).groupBackground()
        }
        .compactMenu().help("Video source · Next camera ⌘K").disabled(studio.busy)
    }
}

struct FormatMenus: View {
    @ObservedObject var studio: Studio

    var body: some View {
        HStack(spacing: 0) {
            Menu {
                ForEach(studio.camera?.sizes ?? [], id: \.self) { size in
                    Button { studio.selectSize(size) } label: {
                        if size == studio.option?.size { Label(size.title, systemImage: "checkmark") }
                        else { Text(size.title) }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(studio.option?.size.title ?? "Resolution")
                    Chevron()
                }.padding(.horizontal, 11).frame(height: 33).contentShape(Rectangle())
            }.compactMenu().help("Camera resolution")
            Color.edge.frame(width: 1, height: 17)
            Menu {
                ForEach(studio.rates, id: \.rate) { option in
                    Button { studio.selectRate(option.rate) } label: {
                        if option.rate == studio.option?.rate { Label(option.rateTitle, systemImage: "checkmark") }
                        else { Text(option.rateTitle) }
                    }
                }
            } label: {
                HStack(spacing: 7) {
                    Text(studio.option?.rateTitle ?? "FPS")
                    Chevron()
                }.padding(.horizontal, 11).frame(height: 33).contentShape(Rectangle())
            }.compactMenu().help("Frame rate")
        }
        .font(.system(size: 12, weight: .medium).monospacedDigit())
        .fixedSize().groupBackground()
        .disabled(studio.busy || studio.option == nil)
    }
}

struct MicrophoneItems: View {
    @ObservedObject var studio: Studio
    var body: some View {
        Button { studio.chooseMicrophone(nil) } label: {
            if studio.output.microphoneID == nil { Label("No Audio", systemImage: "checkmark") }
            else { Text("No Audio") }
        }
        Divider()
        ForEach(studio.microphones, id: \.uniqueID) { device in
            Button { studio.chooseMicrophone(device.uniqueID) } label: {
                if studio.output.microphoneID == device.uniqueID {
                    Label(device.localizedName, systemImage: "checkmark")
                } else { Text(device.localizedName) }
            }
        }
    }
}

private struct DragArea: NSViewRepresentable {
    class Surface: NSView {
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { window?.performZoom(nil) }
            else { window?.performDrag(with: event) }
        }
    }
    func makeNSView(context: Context) -> NSView { Surface() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct TopBar: View {
    @ObservedObject var studio: Studio

    var body: some View {
        HStack(spacing: 10) {
            CameraMenu(studio: studio).fixedSize(horizontal: false, vertical: true)
            FormatMenus(studio: studio)
            Spacer(minLength: 4)
            HStack(spacing: 3) {
                ToolButton(symbol: "rotate.right", title: "Rotate 90° clockwise · ⌘R", action: studio.rotate)
                    .disabled(!studio.live || studio.busy)
                ToolButton(symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", title: "Flip horizontally · ⌘D",
                           active: studio.profile.image.mirrored, action: studio.mirror).disabled(!studio.live)
                Menu {
                    Picker("Guides", selection: $studio.guide) {
                        ForEach(Guide.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.inline).labelsHidden()
                } label: {
                    IconLabel(name: studio.guide.symbol, active: studio.guide != .none)
                }.compactMenu().help("Cycle guides · ⌘G")
                ToolButton(symbol: studio.frozen ? "play.fill" : "pause.fill",
                           title: studio.frozen ? "Resume preview · ⌘L" : "Freeze frame · ⌘L",
                           active: studio.frozen, size: 15, action: studio.toggleFreeze)
                    .disabled(!studio.live || studio.busy)
                Color.edge.frame(width: 1, height: 19).padding(.horizontal, 6)
                ToolButton(symbol: "slider.horizontal.3", title: "Settings · ⌘,", active: studio.showingSettings) {
                    studio.showingSettings.toggle()
                }
            }
        }
        .padding(.leading, 86).padding(.trailing, 14).frame(height: 56)
        .background(DragArea()).background(Color.bar)
        .overlay(alignment: .bottom) { Color.edge.frame(height: 1) }
    }
}

private struct ModeButton: View {
    @ObservedObject var studio: Studio
    let mode: CaptureMode
    @State private var hovered = false

    var body: some View {
        let on = studio.mode == mode
        Button { studio.setMode(mode) } label: {
            HStack(spacing: 7) {
                Image(systemName: mode.symbol).font(.system(size: 14))
                Text(mode.rawValue).font(.system(size: 14, weight: .medium))
            }
            .foregroundStyle(on ? Color.linzaAccent : Color.subdued)
            .frame(width: 96, height: 35)
            .background(on ? Color.linzaAccent.opacity(0.14) : .white.opacity(hovered ? 0.06 : 0), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).disabled(studio.busy && !on).onHover { hovered = $0 }
        .help(mode == .photo ? "Photo mode · ⌘1" : "Video mode · ⌘2")
    }
}

private struct ShutterStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.91 : 1)
            .animation(.easeOut(duration: 0.09), value: configuration.isPressed)
    }
}

private struct Shutter: View {
    @ObservedObject var studio: Studio

    var body: some View {
        let stop = studio.busy
        Button(action: studio.shutter) {
            ZStack {
                Circle().strokeBorder(.white.opacity(studio.shutterEnabled ? 0.95 : 0.37), lineWidth: 3)
                RoundedRectangle(cornerRadius: stop ? 6 : 25, style: .continuous)
                    .fill(studio.mode == .photo ? Color.white : Color.recordRed)
                    .opacity(studio.shutterEnabled ? 1 : 0.35)
                    .frame(width: stop ? 24 : 48, height: stop ? 24 : 48)
            }
            .frame(width: 61, height: 61)
            .contentShape(Circle())
            .animation(.easeInOut(duration: 0.17), value: stop)
        }
        .buttonStyle(ShutterStyle()).disabled(!studio.shutterEnabled)
        .help(studio.shutterTitle + " · Space").accessibilityLabel(studio.shutterTitle)
    }
}

private struct ZoomControl: View {
    @ObservedObject var studio: Studio

    var body: some View {
        HStack(spacing: 0) {
            ToolButton(symbol: "minus", title: "Zoom out · ⌘−", size: 12) { studio.zoomStep(-1) }
                .disabled(studio.profile.image.zoom <= 1)
            Menu {
                ForEach([1, 1.5, 2, 3, 4, 6, 8], id: \.self) { (value: Double) in
                    Button(value.formatted() + "×") { studio.zoom(value) }
                }
            } label: {
                Text(studio.zoomTitle).font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(studio.profile.image.zoom > 1 ? Color.linzaAccent : .white)
                    .frame(width: 46, height: 33).contentShape(Rectangle())
            }.compactMenu().help("Zoom · Reset ⌘0")
            ToolButton(symbol: "plus", title: "Zoom in · ⌘+", size: 12) { studio.zoomStep(1) }
                .disabled(studio.profile.image.zoom >= 8)
        }.groupBackground().disabled(!studio.live)
    }
}

struct BottomBar: View {
    @ObservedObject var studio: Studio

    var body: some View {
        HStack(spacing: 10) {
            Button { studio.showingGallery.toggle() } label: {
                Group {
                    if let file = studio.recent.first {
                        Thumbnail(url: file).id(file).frame(width: 52, height: 40)
                    } else {
                        Image(systemName: "photo.on.rectangle.angled").font(.system(size: 19))
                            .foregroundStyle(studio.showingGallery ? Color.linzaAccent : .white.opacity(0.85))
                            .frame(width: 52, height: 40)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 9)).groupBackground(studio.showingGallery)
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(studio.showingGallery ? Color.linzaAccent : .clear))
            }.buttonStyle(.plain).help("Recent photos and videos · ⌘E").accessibilityLabel("Gallery")
            ToolButton(symbol: "folder", title: "Open capture folder · ⌘O", size: 17, action: studio.openDirectory)
            if studio.mode == .photo {
                Menu {
                    Picker("Self-Timer", selection: $studio.timerDelay) {
                        Text("Off").tag(0)
                        ForEach([3, 5, 10], id: \.self) { Text("\($0) s").tag($0) }
                    }.pickerStyle(.inline).labelsHidden()
                } label: {
                    IconLabel(name: "timer", active: studio.timerDelay > 0, size: 17)
                        .overlay(alignment: .bottomTrailing) {
                            if studio.timerDelay > 0 {
                                Text("\(studio.timerDelay)").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.bar)
                                    .frame(width: 15, height: 15).background(Color.linzaAccent, in: Circle())
                            }
                        }
                }.compactMenu().help("Self-timer").disabled(studio.busy || studio.frozen)
            } else {
                Menu { MicrophoneItems(studio: studio) } label: {
                    IconLabel(name: studio.output.microphoneID == nil ? "mic.slash" : "mic.fill",
                              active: studio.output.microphoneID != nil, size: 17)
                }.compactMenu().help("Microphone: " + studio.microphoneName).disabled(studio.busy)
            }
            Spacer()
            ZoomControl(studio: studio)
            ToolButton(symbol: "arrow.up.left.and.arrow.down.right", title: "Toggle full screen · ⌃⌘F", size: 15) {
                NSApp.keyWindow?.toggleFullScreen(nil)
            }
        }
        .padding(.horizontal, 20).frame(height: 92)
        .overlay {
            HStack(spacing: 20) {
                ModeButton(studio: studio, mode: .photo)
                Shutter(studio: studio)
                ModeButton(studio: studio, mode: .video)
            }
        }
        .background(Color.bar).overlay(alignment: .top) { Color.edge.frame(height: 1) }
    }
}
