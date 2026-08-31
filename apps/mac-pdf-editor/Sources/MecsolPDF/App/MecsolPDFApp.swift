import AppKit
import SwiftUI

@main
struct MecsolPDFApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ObservedObject private var workspace = Workspace.shared

    var body: some Scene {
        WindowGroup {
            ContentView(workspace: workspace)
                .navigationTitle(workspace.windowTitle)
        }
        .commands { AppCommands(workspace: workspace) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Permite ejecutar el binario suelto (swift run) como app con menús.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        Workspace.shared.open(url: URL(fileURLWithPath: filename))
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first { Workspace.shared.open(url: url) }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Workspace.shared.confirmDiscardChanges() ? .terminateNow : .terminateCancel
    }
}
