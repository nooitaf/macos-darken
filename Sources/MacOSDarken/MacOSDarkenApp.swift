import AppKit
import DarkenCore
import Dispatch
import SwiftUI

/// AppKit lifecycle bridge that initializes the screen overlays immediately on launch
/// (even before the user clicks the menu bar icon) and guarantees clean teardown of
/// overlays and ColorSync gamma tables on normal quit or termination signals.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
	let controller = DarkenController()
	private var signalSources: [DispatchSourceSignal] = []

	func applicationDidFinishLaunching(_ notification: Notification) {
		// Hide from the Dock and Cmd+Tab switcher (also enforced by LSUIElement in Info.plist).
		NSApp.setActivationPolicy(.accessory)
		installSignalHandlers()
		controller.start()
	}

	func applicationWillTerminate(_ notification: Notification) {
		controller.stop()
	}

	/// Ensures `Ctrl+C` (SIGINT) or `kill` (SIGTERM) restores hardware ColorSync gamma tables
	/// cleanly when running from the terminal.
	private func installSignalHandlers() {
		for sig in [SIGINT, SIGTERM] {
			signal(sig, SIG_IGN)
			let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
			source.setEventHandler { [weak self] in
				self?.controller.stop()
				NSApp.terminate(nil)
			}
			source.resume()
			signalSources.append(source)
		}
	}
}

@main
struct MacOSDarkenApp: App {
	@NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

	var body: some Scene {
		MenuBarExtra {
			MenuPopoverView(controller: appDelegate.controller)
		} label: {
			MenuBarIconView(controller: appDelegate.controller)
		}
		.menuBarExtraStyle(.window)
	}
}
