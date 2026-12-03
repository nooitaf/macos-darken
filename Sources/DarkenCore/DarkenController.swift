import AppKit
import Combine
import Foundation

/// Central state owner and lifecycle coordinator for the Darken utility.
///
/// Manages:
/// - Persisted user preferences (`isEnabled`, `darkness`, `pattern`, `isRedModeEnabled`)
/// - Per-display click-through `OverlayWindow` instances
/// - Hardware red-only color filtering via `RedFilterController`
/// - Display hotplug, wake-from-sleep, and Space change notifications
@MainActor
public final class DarkenController: ObservableObject {
	/// Minimum darkness fraction (`0%` black pixels).
	public static let minDarkness: Double = 0.0

	/// Safety cap (`90%` black pixels) so the display never goes completely pitch-black
	/// and the user can always locate the cursor and menu bar to adjust or disable darkening.
	public static let maxDarkness: Double = 0.90

	/// Initial darkness level on first launch.
	public static let defaultDarkness: Double = 0.35

	private enum DefaultsKey {
		static let isEnabled = "darken.isEnabled"
		static let darkness = "darken.darkness"
		static let pattern = "darken.pattern"
		static let isRedModeEnabled = "darken.isRedModeEnabled"
	}

	/// Master switch for screen effects (pixel darkening overlay and red filter).
	/// Unchecking preserves the slider and red-mode selections so re-enabling restores them.
	@Published public var isEnabled: Bool {
		didSet {
			guard oldValue != isEnabled else { return }
			defaults.set(isEnabled, forKey: DefaultsKey.isEnabled)
			applyScreenEffects()
		}
	}

	/// Fraction of pixels darkened (`0.0...0.90`). Automatically clamped for safety.
	@Published public var darkness: Double {
		didSet {
			let clamped = Self.clampDarkness(darkness)
			if darkness != clamped {
				darkness = clamped
				return
			}
			guard oldValue != darkness else { return }
			defaults.set(darkness, forKey: DefaultsKey.darkness)
			applyScreenEffects()
		}
	}

	/// Pixel distribution pattern used by the overlay (Blue Noise, White Noise, Ordered, or Solid).
	@Published public var pattern: DarkenPattern {
		didSet {
			guard oldValue != pattern else { return }
			defaults.set(pattern.rawValue, forKey: DefaultsKey.pattern)
			applyScreenEffects()
		}
	}

	/// When `true` (and `isEnabled` is `true`), zeroes green and blue display channels
	/// in hardware so only red light passes through.
	@Published public var isRedModeEnabled: Bool {
		didSet {
			guard oldValue != isRedModeEnabled else { return }
			defaults.set(isRedModeEnabled, forKey: DefaultsKey.isRedModeEnabled)
			applyScreenEffects()
		}
	}

	/// `true` when the pixel overlay window should currently be visible on screen.
	public var isOverlayVisible: Bool {
		isEnabled && darkness > 0.0001
	}

	/// `true` when the hardware red-only display filter should currently be active.
	public var isRedFilterActive: Bool {
		isEnabled && isRedModeEnabled
	}

	/// `true` when any screen effect (pixel overlay or red filter) is actively applied.
	public var isEffectivelyActive: Bool {
		isOverlayVisible || isRedFilterActive
	}

	/// Rounded darkness percentage (`0...90`) for UI display.
	public var darknessPercent: Int {
		Int((darkness * 100.0).rounded())
	}

	/// Compact status text shown in the menu header (`Off`, `35%`, `Red`, or `35% · Red`).
	public var statusSummary: String {
		if !isEffectivelyActive {
			return "Off"
		}
		if isOverlayVisible && isRedFilterActive {
			return "\(darknessPercent)% · Red"
		}
		if isRedFilterActive {
			return "Red"
		}
		return "\(darknessPercent)%"
	}

	/// SF Symbol used in the macOS menu bar: filled sun when active, outlined sun when off.
	public var statusBarSymbolName: String {
		isEffectivelyActive ? "sun.max.fill" : "sun.max"
	}

	private let defaults: UserDefaults
	private let redFilter = RedFilterController()
	private var overlayWindows: [OverlayWindow] = []
	private var observers: [NSObjectProtocol] = []
	private var isStarted = false

	public init(defaults: UserDefaults = .standard) {
		self.defaults = defaults

		if defaults.object(forKey: DefaultsKey.isEnabled) != nil {
			self.isEnabled = defaults.bool(forKey: DefaultsKey.isEnabled)
		} else {
			self.isEnabled = true
		}

		if defaults.object(forKey: DefaultsKey.darkness) != nil {
			self.darkness = Self.clampDarkness(defaults.double(forKey: DefaultsKey.darkness))
		} else {
			self.darkness = Self.defaultDarkness
		}

		if let rawPattern = defaults.string(forKey: DefaultsKey.pattern),
		   let savedPattern = DarkenPattern(rawValue: rawPattern) {
			self.pattern = savedPattern
		} else {
			self.pattern = .blueNoise
		}

		self.isRedModeEnabled = defaults.bool(forKey: DefaultsKey.isRedModeEnabled)
	}

	/// Clamps arbitrary/non-finite darkness values safely into `minDarkness...maxDarkness`.
	public static func clampDarkness(_ value: Double) -> Double {
		guard value.isFinite else { return minDarkness }
		return min(max(value, minDarkness), maxDarkness)
	}

	/// Called when the user drags the Darkness slider. Automatically checks `Enable`
	/// if the user raises darkness above `0%` while currently disabled.
	public func setDarknessFromSlider(_ value: Double) {
		let clamped = Self.clampDarkness(value)
		darkness = clamped
		if !isEnabled && clamped > 0.0 {
			isEnabled = true
		}
	}

	/// Called when the user toggles Red Mode. Automatically checks `Enable` when turning
	/// Red Mode on while currently disabled so the effect appears immediately.
	public func setRedModeFromUser(_ enabled: Bool) {
		isRedModeEnabled = enabled
		if enabled && !isEnabled {
			isEnabled = true
		}
	}

	/// Creates per-display overlay windows, applies active effects, and registers system observers.
	/// Safe to call multiple times (idempotent).
	public func start() {
		guard !isStarted else { return }
		isStarted = true

		let appCenter = NotificationCenter.default
		observers.append(
			appCenter.addObserver(
				forName: NSApplication.didChangeScreenParametersNotification,
				object: nil,
				queue: .main
			) { [weak self] _ in
				Task { @MainActor in
					self?.rebuildOverlays()
				}
			}
		)

		let workspaceCenter = NSWorkspace.shared.notificationCenter
		observers.append(
			workspaceCenter.addObserver(
				forName: NSWorkspace.screensDidWakeNotification,
				object: nil,
				queue: .main
			) { [weak self] _ in
				Task { @MainActor in
					self?.handleWakeFromSleep()
				}
			}
		)

		observers.append(
			workspaceCenter.addObserver(
				forName: NSWorkspace.activeSpaceDidChangeNotification,
				object: nil,
				queue: .main
			) { [weak self] _ in
				Task { @MainActor in
					self?.reassertOverlayOrder()
				}
			}
		)

		rebuildOverlays()
	}

	/// Tears down all overlay windows, removes observers, and restores normal ColorSync gamma.
	/// Always called before application exit so the user is never left with a filtered screen.
	public func stop() {
		for observer in observers {
			NotificationCenter.default.removeObserver(observer)
			NSWorkspace.shared.notificationCenter.removeObserver(observer)
		}
		observers.removeAll()

		for window in overlayWindows {
			window.orderOut(nil)
			window.close()
		}
		overlayWindows.removeAll()

		redFilter.restoreAllDisplays()
		isStarted = false
	}

	/// Reconciles overlay windows with the current `NSScreen.screens` list and reapplies effects.
	public func rebuildOverlays() {
		guard isStarted else { return }

		let screens = NSScreen.screens
		if overlayWindows.count != screens.count {
			for window in overlayWindows {
				window.orderOut(nil)
				window.close()
			}
			overlayWindows = screens.map { OverlayWindow(screen: $0) }
		}

		applyScreenEffects()
	}

	/// WindowServer can briefly reset ColorSync gamma tables right after wake, so we
	/// reapply both immediately and once more after a short delay.
	private func handleWakeFromSleep() {
		rebuildOverlays()
		Task { @MainActor [weak self] in
			try? await Task.sleep(nanoseconds: 500_000_000)
			self?.redFilter.reapplyIfNeeded()
			self?.reassertOverlayOrder()
		}
	}

	/// Ensures overlay windows remain above newly entered full-screen Spaces without taking focus.
	private func reassertOverlayOrder() {
		guard isStarted, isOverlayVisible else { return }
		for window in overlayWindows {
			window.orderFrontRegardless()
		}
	}

	/// Applies both the tiled pixel overlay (sharing one generated tile across all monitors)
	/// and the hardware red-only display filter.
	private func applyScreenEffects() {
		guard isStarted else { return }

		let screens = NSScreen.screens
		if overlayWindows.count != screens.count {
			rebuildOverlays()
			return
		}

		let visible = isOverlayVisible
		let tileImage = visible ? PatternGenerator.makeTileImage(pattern: pattern, darkness: darkness) : nil

		for (window, screen) in zip(overlayWindows, screens) {
			window.update(
				for: screen,
				pattern: pattern,
				darkness: darkness,
				tileImage: tileImage,
				visible: visible
			)
		}

		redFilter.setEnabled(isRedFilterActive)
	}
}
