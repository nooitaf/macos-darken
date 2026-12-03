import AppKit
import CoreGraphics
import Foundation

/// Applies a hardware red-only optical filter across all active displays using
/// CoreGraphics 1D display transfer (gamma) lookup tables.
///
/// Setting the green and blue LUTs to `0.0` while preserving each display's red LUT
/// eliminates 100% of green and blue subpixel output at the display pipeline level:
/// pure black stays pitch black, the hardware cursor and full-screen videos are filtered,
/// and no special macOS privacy permissions are required.
@MainActor
public final class RedFilterController {
	/// Pure helper that builds `(red, green, blue)` gamma tables for red-only mode
	/// by preserving the input red channel and zeroing green and blue.
	public static func makeRedOnlyTables(preservingRed red: [CGGammaValue]) -> (
		red: [CGGammaValue],
		green: [CGGammaValue],
		blue: [CGGammaValue]
	) {
		let zeros = [CGGammaValue](repeating: 0.0, count: red.count)
		return (red: red, green: zeros, blue: zeros)
	}

	private var isApplied = false

	public init() {}

	/// Enables or disables the hardware red-only display filter across all displays.
	///
	/// Disabling calls `CGDisplayRestoreColorSyncSettings()` so macOS restores each
	/// display's exact ICC profile, Night Shift, and True Tone state.
	public func setEnabled(_ enabled: Bool) {
		if enabled {
			applyToAllDisplays()
			isApplied = true
		} else if isApplied {
			restoreAllDisplays()
		}
	}

	/// Re-applies the red-only transfer tables if currently active (e.g., after wake
	/// from sleep or a display configuration change).
	public func reapplyIfNeeded() {
		guard isApplied else { return }
		applyToAllDisplays()
	}

	/// Restores macOS's normal ColorSync gamma tables across all displays.
	public func restoreAllDisplays() {
		CGDisplayRestoreColorSyncSettings()
		isApplied = false
	}

	private func applyToAllDisplays() {
		for displayID in activeDisplayIDs() {
			applyRedFilter(to: displayID)
		}
	}

	private func activeDisplayIDs() -> [CGDirectDisplayID] {
		var displayCount: UInt32 = 0
		guard CGGetOnlineDisplayList(0, nil, &displayCount) == .success, displayCount > 0 else {
			return [CGMainDisplayID()]
		}
		var displays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
		guard CGGetOnlineDisplayList(displayCount, &displays, &displayCount) == .success else {
			return [CGMainDisplayID()]
		}
		return Array(displays.prefix(Int(displayCount)))
	}

	private func applyRedFilter(to displayID: CGDirectDisplayID) {
		let capacity = Int(CGDisplayGammaTableCapacity(displayID))
		if capacity > 0 {
			var red = [CGGammaValue](repeating: 0, count: capacity)
			var green = [CGGammaValue](repeating: 0, count: capacity)
			var blue = [CGGammaValue](repeating: 0, count: capacity)
			var sampleCount: UInt32 = 0

			let readErr = CGGetDisplayTransferByTable(
				displayID,
				UInt32(capacity),
				&red,
				&green,
				&blue,
				&sampleCount
			)
			if readErr == .success, sampleCount > 0 {
				let count = Int(sampleCount)
				let tables = Self.makeRedOnlyTables(preservingRed: Array(red.prefix(count)))
				var r = tables.red
				var g = tables.green
				var b = tables.blue
				let writeErr = CGSetDisplayTransferByTable(displayID, sampleCount, &r, &g, &b)
				if writeErr == .success {
					return
				}
			}
		}

		// Fallback if table read/write is unavailable for a virtual or external display.
		CGSetDisplayTransferByFormula(
			displayID,
			0.0, 1.0, 1.0,
			0.0, 0.0, 1.0,
			0.0, 0.0, 1.0
		)
	}
}
