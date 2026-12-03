import AppKit
import SwiftUI

/// Menu bar status icon view observing `DarkenController` directly so the sun icon
/// immediately updates between outlined (`sun.max`) and filled (`sun.max.fill`).
public struct MenuBarIconView: View {
	@ObservedObject private var controller: DarkenController

	public init(controller: DarkenController) {
		self.controller = controller
	}

	public var body: some View {
		Image(systemName: controller.statusBarSymbolName)
			.accessibilityLabel("Darken")
	}
}

/// Control Center-style popover presented when clicking the menu bar sun icon.
public struct MenuPopoverView: View {
	@ObservedObject private var controller: DarkenController

	public init(controller: DarkenController) {
		self.controller = controller
	}

	private var darknessBinding: Binding<Double> {
		Binding(
			get: { controller.darkness },
			set: { controller.setDarknessFromSlider($0) }
		)
	}

	private var redModeBinding: Binding<Bool> {
		Binding(
			get: { controller.isRedModeEnabled },
			set: { controller.setRedModeFromUser($0) }
		)
	}

	public var body: some View {
		VStack(alignment: .leading, spacing: 10) {
			// Master enable checkmark and compact live status readout.
			HStack {
				Toggle("Enable", isOn: $controller.isEnabled)
					.toggleStyle(.checkbox)
					.font(.system(size: 13, weight: .medium))

				Spacer()

				Text(controller.statusSummary)
					.font(.system(size: 12, weight: .medium).monospacedDigit())
					.foregroundStyle(.secondary)
			}
			.padding(.horizontal, 12)
			.padding(.top, 10)

			Divider()
				.padding(.horizontal, 10)

			// Screen darkness slider (0%..90% black pixel coverage) + Red Mode filter toggle.
			VStack(alignment: .leading, spacing: 8) {
				VStack(alignment: .leading, spacing: 6) {
					HStack {
						Text("Darkness")
							.font(.system(size: 11, weight: .semibold))
							.foregroundStyle(.secondary)

						Spacer()

						Text("\(controller.darknessPercent)%")
							.font(.system(size: 11).monospacedDigit())
							.foregroundStyle(.secondary)
					}

					HStack(spacing: 8) {
						Image(systemName: "sun.max")
							.font(.system(size: 12))
							.foregroundStyle(.secondary)

						Slider(
							value: darknessBinding,
							in: DarkenController.minDarkness...DarkenController.maxDarkness
						)
						.controlSize(.small)

						Image(systemName: "moon.fill")
							.font(.system(size: 11))
							.foregroundStyle(.secondary)
					}
				}

				HStack {
					Toggle("Red Mode", isOn: redModeBinding)
						.toggleStyle(.checkbox)
						.font(.system(size: 13))

					Spacer()

					Text("Red light only")
						.font(.system(size: 10))
						.foregroundStyle(.secondary)
				}
			}
			.padding(.horizontal, 12)

			Divider()
				.padding(.horizontal, 10)

			// Pixel distribution pattern selector (stays open on click for live comparison).
			VStack(alignment: .leading, spacing: 2) {
				Text("Pattern")
					.font(.system(size: 11, weight: .semibold))
					.foregroundStyle(.secondary)
					.padding(.horizontal, 12)
					.padding(.bottom, 2)

				ForEach(DarkenPattern.allCases) { mode in
					PatternRow(
						pattern: mode,
						isSelected: controller.pattern == mode
					) {
						controller.pattern = mode
					}
				}
			}

			Divider()
				.padding(.horizontal, 10)

			MenuActionRow(title: "Quit", shortcut: "⌘Q") {
				controller.stop()
				NSApplication.shared.terminate(nil)
			}
			.keyboardShortcut("q", modifiers: .command)
			.padding(.bottom, 6)
		}
		.frame(width: 248)
	}
}

/// Native-looking hoverable menu row with a leading checkmark for pattern selection.
private struct PatternRow: View {
	let pattern: DarkenPattern
	let isSelected: Bool
	let action: () -> Void

	@State private var isHovered = false

	var body: some View {
		Button(action: action) {
			HStack(spacing: 8) {
				Image(systemName: "checkmark")
					.font(.system(size: 11, weight: .semibold))
					.frame(width: 14, alignment: .center)
					.opacity(isSelected ? 1.0 : 0.0)

				VStack(alignment: .leading, spacing: 1) {
					Text(pattern.title)
						.font(.system(size: 13))
					Text(pattern.subtitle)
						.font(.system(size: 10))
						.foregroundStyle(isHovered ? AnyShapeStyle(.primary.opacity(0.8)) : AnyShapeStyle(.secondary))
				}

				Spacer()
			}
			.padding(.horizontal, 8)
			.padding(.vertical, 4)
			.contentShape(Rectangle())
			.background(
				RoundedRectangle(cornerRadius: 5, style: .continuous)
					.fill(isHovered ? Color.primary.opacity(0.1) : Color.clear)
			)
		}
		.buttonStyle(.plain)
		.padding(.horizontal, 6)
		.onHover { hovering in
			isHovered = hovering
		}
	}
}

/// Hoverable action row styled after standard macOS menu items (used for Quit).
private struct MenuActionRow: View {
	let title: String
	let shortcut: String
	let action: () -> Void

	@State private var isHovered = false

	var body: some View {
		Button(action: action) {
			HStack {
				Text(title)
					.font(.system(size: 13))

				Spacer()

				Text(shortcut)
					.font(.system(size: 12))
					.foregroundStyle(.secondary)
			}
			.padding(.horizontal, 8)
			.padding(.vertical, 5)
			.contentShape(Rectangle())
			.background(
				RoundedRectangle(cornerRadius: 5, style: .continuous)
					.fill(isHovered ? Color.primary.opacity(0.1) : Color.clear)
			)
		}
		.buttonStyle(.plain)
		.padding(.horizontal, 6)
		.onHover { hovering in
			isHovered = hovering
		}
	}
}
