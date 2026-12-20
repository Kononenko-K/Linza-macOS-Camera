import SwiftUI

private struct AdjustmentSlider: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var neutral: Double = 0
    var percent = true

    var body: some View {
        VStack(spacing: 5) {
            HStack {
                Text(label)
                Spacer()
                Button { value = neutral } label: {
                    Text(percent ? String(format: "%.0f %%", value * 100) : String(format: "%+.2f EV", value))
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(abs(value - neutral) > 0.0001 ? Color.linzaAccent : Color.subdued)
                }.buttonStyle(.plain).help("Reset value")
            }
            Slider(value: $value, in: range).controlSize(.small).accessibilityLabel(label)
        }
    }
}

struct Inspector: View {
    @ObservedObject var studio: Studio

    private func lock(_ title: String, _ path: WritableKeyPath<CameraLocks, Bool>) -> some View {
        Toggle(title, isOn: Binding(get: { studio.locks[keyPath: path] }, set: { studio.setLock(path, enabled: $0) }))
            .toggleStyle(.switch).controlSize(.small).disabled(!studio.live)
    }

    private var imageSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Image").font(.headline)
                Spacer()
                Button("Reset") { studio.profile.image.adjustments = Adjustments() }
                    .font(.system(size: 12)).buttonStyle(.plain).foregroundStyle(Color.linzaAccent)
                    .disabled(studio.profile.image.adjustments == Adjustments())
            }
            AdjustmentSlider(label: "Exposure", value: $studio.profile.image.adjustments.exposure,
                             range: -2...2, percent: false)
            AdjustmentSlider(label: "Contrast", value: $studio.profile.image.adjustments.contrast,
                             range: 0...2, neutral: 1)
            AdjustmentSlider(label: "Saturation", value: $studio.profile.image.adjustments.saturation,
                             range: 0...2, neutral: 1)
            AdjustmentSlider(label: "Warmth", value: $studio.profile.image.adjustments.warmth, range: -1...1)
            AdjustmentSlider(label: "Sharpness", value: $studio.profile.image.adjustments.sharpness, range: 0...2)
            if let camera = studio.camera, camera.canLockExposure || camera.canLockFocus || camera.canLockWhiteBalance {
                Divider()
                Text("Camera Locks").font(.headline)
                if camera.canLockFocus { lock("Focus", \.focus) }
                if camera.canLockExposure { lock("Exposure", \.exposure) }
                if camera.canLockWhiteBalance { lock("White Balance", \.whiteBalance) }
            }
        }
    }

    private var outputSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Capture").font(.headline)
            HStack {
                Text("Photo")
                Spacer()
                Picker("Photo Format", selection: $studio.output.photo) {
                    ForEach(PhotoFormat.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 134)
            }
            if studio.output.photo == .jpeg {
                AdjustmentSlider(label: "JPEG Quality", value: $studio.output.quality, range: 0.4...1, neutral: 0.95)
            }
            HStack {
                Text("Video (MP4)")
                Spacer()
                Picker("Video Codec", selection: $studio.output.codec) {
                    ForEach(MovieCodec.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 134)
            }
            HStack {
                Text("Microphone")
                Spacer()
                Menu { MicrophoneItems(studio: studio) } label: {
                    HStack {
                        Text(studio.microphoneName).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    }.font(.system(size: 12)).padding(.horizontal, 10).frame(width: 134, height: 28).groupBackground()
                }.compactMenu().help(studio.microphoneName)
            }
            Button(action: studio.chooseDirectory) {
                HStack {
                    Image(systemName: "folder").foregroundStyle(Color.linzaAccent)
                    Text(studio.output.directory.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text("Change…").foregroundStyle(Color.subdued).font(.system(size: 12))
                }.padding(9).groupBackground()
            }.buttonStyle(.plain).help(studio.output.directory.path)
        }.disabled(studio.busy)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                imageSection.disabled(studio.camera == nil)
                Divider()
                outputSection
            }.padding(18)
        }
        .frame(width: 270)
        .background(Color(red: 0.095, green: 0.09, blue: 0.12))
        .overlay(alignment: .leading) { Color.edge.frame(width: 1) }
    }
}
