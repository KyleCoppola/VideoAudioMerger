import AppKit
import SwiftUI

@main
struct VideoAudioMergerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Video Audio Merger", id: "main") {
            ContentView(model: appDelegate.model)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 936, height: 612)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Choose Video…") { appDelegate.model.chooseInput(.video) }
                    .keyboardShortcut("o")
                Button("Choose Audio…") { appDelegate.model.chooseInput(.audio) }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .help) {
                Button("Video Audio Merger Help") { appDelegate.model.showingHelp = true }
                    .keyboardShortcut("?", modifiers: .command)
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await model.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
