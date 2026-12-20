import SwiftUI
import AVFoundation

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var studio: Studio?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    @MainActor func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        studio?.prepareToQuit() ?? .terminateNow
    }
}

@main
struct Linza: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var studio = Studio()

    var body: some Scene {
        Window("Linza", id: "camera") {
            CameraWindow(studio: studio)
                .onAppear {
                    delegate.studio = studio
                    studio.start()
                }
                .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasConnectedNotification)
                    .merge(with: NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification))
                    .debounce(for: .milliseconds(200), scheduler: RunLoop.main)) { _ in studio.refresh() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    studio.refresh()
                    if studio.showingGallery { studio.reloadGallery() }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1056, height: 742)
        .commands { CameraCommands(studio: studio) }
    }
}

private struct CameraCommands: Commands {
    @ObservedObject var studio: Studio

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { studio.showingSettings.toggle() }.keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button("Save Frame", action: studio.saveFrame).keyboardShortcut("s")
                .disabled(!studio.live || studio.savingPhoto || studio.countdown != nil)
            Button("Open Capture Folder", action: studio.openDirectory).keyboardShortcut("o")
            Button("Choose Capture Folder…", action: studio.chooseDirectory).disabled(studio.busy)
        }
        CommandMenu("Camera") {
            Button(studio.shutterTitle, action: studio.shutter).keyboardShortcut(.space, modifiers: [])
                .disabled(!studio.shutterEnabled)
            Button("Photo") { studio.setMode(.photo) }.keyboardShortcut("1").disabled(studio.busy)
            Button("Video") { studio.setMode(.video) }.keyboardShortcut("2").disabled(studio.busy)
            Divider()
            Button("Next Camera", action: studio.nextCamera).keyboardShortcut("k")
                .disabled(studio.busy || studio.cameras.isEmpty)
            Button(studio.phase == .off ? "Turn Camera On" : "Turn Camera Off") {
                if studio.phase == .off { studio.refresh(restart: true) } else { studio.turnOff() }
            }.disabled(studio.busy || !(studio.live || studio.phase == .off))
            Divider()
            Button(studio.frozen ? "Resume Preview" : "Freeze Frame", action: studio.toggleFreeze)
                .keyboardShortcut("l").disabled(studio.busy || !studio.live)
            Button("Rotate 90° Clockwise", action: studio.rotate).keyboardShortcut("r").disabled(studio.busy || !studio.live)
            Button("Flip Horizontally", action: studio.mirror).keyboardShortcut("d").disabled(!studio.live)
        }
        CommandGroup(before: .toolbar) {
            Button("Zoom In") { studio.zoomStep(1) }.keyboardShortcut("+").disabled(!studio.live)
            Button("Zoom Out") { studio.zoomStep(-1) }.keyboardShortcut("-").disabled(!studio.live)
            Button("Reset Zoom") { studio.zoom(1) }.keyboardShortcut("0").disabled(!studio.live)
            Divider()
            Button("Cycle Guides", action: studio.toggleGuide).keyboardShortcut("g")
            Button(studio.showingGallery ? "Hide Gallery" : "Show Gallery") {
                studio.showingGallery.toggle()
            }.keyboardShortcut("e")
        }
    }
}
