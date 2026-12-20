import SwiftUI
import AVFoundation

struct Thumbnail: View {
    let url: URL
    @State private var bitmap: CGImage?

    private static func load(_ url: URL) async -> CGImage? {
        if url.pathExtension == "mp4" {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.maximumSize = CGSize(width: 280, height: 280)
            generator.appliesPreferredTrackTransform = true
            return try? await generator.image(at: .zero).image
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 280,
            kCGImageSourceCreateThumbnailWithTransform: true
        ] as CFDictionary)
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.white.opacity(0.06)
                if let bitmap {
                    Image(decorative: bitmap, scale: 1).resizable().aspectRatio(contentMode: .fill)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                }
                if url.pathExtension == "mp4" {
                    Image(systemName: "play.fill").font(.system(size: 12))
                        .padding(6).background(.black.opacity(0.6), in: Circle())
                }
            }
        }
        .clipped()
        .task(id: url) { bitmap = await Self.load(url) }
    }
}

struct Gallery: View {
    @ObservedObject var studio: Studio

    var body: some View {
        HStack(spacing: 0) {
            if studio.recent.isEmpty {
                Text("Your photos and videos will appear here").foregroundStyle(Color.subdued)
                    .frame(maxWidth: .infinity)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 9) {
                        ForEach(studio.recent, id: \.self) { url in
                            Button { NSWorkspace.shared.open(url) } label: {
                                Thumbnail(url: url).frame(width: 91, height: 60)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.edge))
                            }
                            .buttonStyle(.plain).help(url.lastPathComponent)
                            .accessibilityLabel(url.lastPathComponent)
                            .onDrag { NSItemProvider(object: url as NSURL) }
                            .contextMenu {
                                Button("Open") { NSWorkspace.shared.open(url) }
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                                Button("Copy File") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.writeObjects([url as NSURL])
                                }
                            }
                        }
                    }.padding(.horizontal, 16)
                }
            }
            ToolButton(symbol: "xmark", title: "Hide gallery", size: 12) { studio.showingGallery = false }
                .padding(.horizontal, 10)
        }
        .frame(height: 84).background(Color.bar.opacity(0.8))
        .onAppear { studio.reloadGallery() }
    }
}
