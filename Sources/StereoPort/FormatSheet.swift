import SwiftUI
import StereoCore

struct FormatSheet: View {
    let library: Library
    let item: MediaItem
    @State private var format: MediaFormat
    @Environment(\.dismiss) private var dismiss

    init(library: Library, item: MediaItem) {
        self.library = library
        self.item = item
        _format = State(initialValue: library.format(item))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Thumbnail(item: item)
            Text(item.title).font(.title2.bold()).lineLimit(2)
            Text("\(item.width) × \(item.height)  ·  \(item.url.pathExtension.uppercased())  ·  Detected \(item.format.label)")
                .foregroundStyle(.secondary)
            Picker("Projection", selection: $format.projection) {
                Text("Flat").tag(Projection.flat)
                Text("VR180").tag(Projection.vr180)
                Text("360°").tag(Projection.vr360)
            }.pickerStyle(.segmented)
            Picker("Eye layout", selection: $format.layout) {
                Text("Mono").tag(StereoLayout.mono)
                Text("Side by side").tag(StereoLayout.sbs)
                Text("Top / bottom").tag(StereoLayout.tb)
            }.pickerStyle(.segmented)
            if format.layout != .mono {
                Toggle("Swap left and right eyes", isOn: $format.reversed)
                if format.projection == .flat { Toggle("Half-resolution packing", isOn: $format.half) }
            }
            Divider()
            HStack {
                Button("Use detected format") {
                    library.save(nil, for: item)
                    dismiss()
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    if format.layout == .mono { format.reversed = false }
                    if format.layout == .mono || format.projection != .flat { format.half = false }
                    library.save(format, for: item)
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 414).padding(24)
    }
}
