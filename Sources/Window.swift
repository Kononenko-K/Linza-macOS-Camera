import SwiftUI
import AVFoundation

struct CameraWindow: View {
    @ObservedObject var studio: Studio

    var body: some View {
        VStack(spacing: 0) {
            TopBar(studio: studio)
            HStack(spacing: 0) {
                Viewfinder(studio: studio).frame(maxWidth: .infinity, maxHeight: .infinity)
                if studio.showingSettings {
                    Inspector(studio: studio).transition(.move(edge: .trailing))
                }
            }.clipped()
            if studio.showingGallery { Gallery(studio: studio).transition(.move(edge: .bottom)) }
            BottomBar(studio: studio)
        }
        .frame(minWidth: 752, minHeight: 500)
        .ignoresSafeArea(.container, edges: .top)
        .background(Color.bar.ignoresSafeArea())
        .tint(Color.linzaAccent)
        .preferredColorScheme(.dark)
        .animation(.easeInOut(duration: 0.18), value: studio.showingSettings)
        .animation(.easeInOut(duration: 0.18), value: studio.showingGallery)
        .alert("Linza", isPresented: Binding(get: { studio.alert != nil }, set: { if !$0 { studio.alert = nil } })) {
            Button("OK") { studio.alert = nil }
        } message: { Text(studio.alert ?? "") }
        .alert("Microphone Access Denied", isPresented: $studio.micDenied) {
            Button("Open System Settings") { studio.openPrivacy(.audio) }
            Button("Disable Audio") { studio.chooseMicrophone(nil) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Allow Linza to use the microphone in System Settings or record without audio.") }
    }
}
