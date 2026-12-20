import SwiftUI
import AppKit

@main
struct DeLinkPDFApp: App {
    var body: some Scene {
        WindowGroup("DeLinkPDF") {
            ContentView()
                .frame(minWidth: 700, minHeight: 520)
        }
        .windowResizability(.contentMinSize)
    }
}
