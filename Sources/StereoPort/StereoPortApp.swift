import SwiftUI
import StereoCore

@main
struct StereoPortApp: App {
    @State private var library = Library()

    var body: some Scene {
        Window("StereoPort", id: "library") {
            LibraryView(library: library)
                .frame(minWidth: 890, minHeight: 610)
                .preferredColorScheme(.dark)
                .tint(.sea)
                .onAppear {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                    library.rescan()
                }
                .onDisappear { library.stop() }
                .task {
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(5))
                        if !Task.isCancelled { library.checkNetwork() }
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1140, height: 775)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Folders…", action: library.chooseFolders).keyboardShortcut("o")
                Button("Rescan Library", action: library.rescan).keyboardShortcut("r")
                    .disabled(library.folders.isEmpty || library.progress != nil)
                Button("Connection Settings…") { library.showNetwork = true }
                    .keyboardShortcut(",")
            }
        }
    }
}
