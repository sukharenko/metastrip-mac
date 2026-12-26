import AppKit
import SwiftUI

@main
struct MetaStripApp: App {
    @State private var viewModel = MetaStripViewModel()

    var body: some Scene {
        WindowGroup("MetaStrip") {
            ContentView(viewModel: viewModel)
                .onOpenURL { url in
                    viewModel.addURLs([url])
                }
        }
        .defaultSize(width: 820, height: 600)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Files…") {
                    viewModel.presentOpenPanel()
                }
                .keyboardShortcut("o", modifiers: .command)
            }
        }
    }
}
