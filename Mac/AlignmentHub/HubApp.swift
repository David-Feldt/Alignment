import AppKit
import HubKit
import SwiftUI

@main
enum Main {
    static func main() {
        // For capturing history from a terminal that already has access.
        if CommandLine.arguments.contains("--collect") {
            do {
                let problem = Collector().collect(into: try HubStore())
                print(problem ?? "Collected.")
                exit(problem == nil ? 0 : 1)
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        }
        HubApp.main()
    }
}

struct HubApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuPanel().environment(delegate.model)
        } label: {
            Image(systemName: delegate.model.needsAttention ? "exclamationmark.triangle" : "chart.bar.xaxis")
                .accessibilityLabel("Alignment Hub")
        }
        .menuBarExtraStyle(.window)
    }
}

/// Opening the app always shows the window, because the notch or a full
/// menu bar can hide the icon. Starting at login stays quiet.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = HubModel()
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        let launch = NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: keyAEPropData)
        if launch?.enumCodeValue != keyAELaunchedAsLogInItem { showWindow() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func showWindow() {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1140, height: 840),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "Alignment Hub"
            // The theme is ink on white paper, in dark mode too, as on the phone.
            window.appearance = NSAppearance(named: .aqua)
            window.backgroundColor = .white
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 900, height: 560)
            let host = NSHostingView(rootView: MainView().environment(model))
            host.sizingOptions = []
            window.contentView = host
            window.center()
            self.window = window
        }
        model.refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
