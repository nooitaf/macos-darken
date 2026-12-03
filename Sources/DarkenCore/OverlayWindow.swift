import AppKit
import QuartzCore

/// Layer-backed view that renders the screen-darkening mask with 1:1 physical pixel accuracy.
///
/// Instead of allocating a full-screen 20+ MB bitmap backing store (which would lag on slider
/// drags and waste VRAM on 5K/Retina displays), pixel-dither modes tile a single 128×128
/// `CGImage` (~64 KB) across the entire display using two nested `CAReplicatorLayer`s:
/// - `rowReplicator` repeats `tileLayer` horizontally across the screen width.
/// - `gridReplicator` repeats `rowReplicator` vertically across the screen height.
///
/// Setting `contentsScale = backingScale`, `.nearest` minification/magnification filters, and
/// `allowsEdgeAntialiasing = false` ensures every pixel in the 128×128 mask maps directly to
/// one physical backing pixel with zero resampling or seam artifacts.
@MainActor
public final class OverlayView: NSView {
	private let solidLayer = CALayer()
	private let tileLayer = CALayer()
	private let rowReplicator = CAReplicatorLayer()
	private let gridReplicator = CAReplicatorLayer()

	private var currentScale: CGFloat = 2.0
	private var currentPattern: DarkenPattern = .blueNoise
	private var currentDarkness: Double = 0.0
	private var currentTileImage: CGImage?

	public override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		autoresizingMask = [.width, .height]
		setupLayers()
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	private func setupLayers() {
		wantsLayer = true
		let root = CALayer()
		// Clip any overhanging partial tile cleanly at the display edge.
		root.masksToBounds = true
		root.backgroundColor = CGColor.clear
		layer = root

		solidLayer.backgroundColor = CGColor.clear
		solidLayer.isHidden = true

		// Disable interpolation so black and transparent pixels stay binary 1:1 hardware pixels.
		tileLayer.magnificationFilter = .nearest
		tileLayer.minificationFilter = .nearest
		tileLayer.allowsEdgeAntialiasing = false
		tileLayer.contentsGravity = .resize

		rowReplicator.masksToBounds = false
		rowReplicator.addSublayer(tileLayer)

		gridReplicator.masksToBounds = false
		gridReplicator.addSublayer(rowReplicator)

		root.addSublayer(solidLayer)
		root.addSublayer(gridReplicator)
	}

	public override func layout() {
		super.layout()
		applyLayoutAndContents()
	}

	/// Updates the rendered pattern, darkness level, tile image, and Retina backing scale.
	public func configure(
		pattern: DarkenPattern,
		darkness: Double,
		tileImage: CGImage?,
		backingScale: CGFloat
	) {
		currentPattern = pattern
		currentDarkness = min(max(darkness, 0.0), 1.0)
		currentTileImage = tileImage
		currentScale = max(backingScale, 1.0)
		applyLayoutAndContents()
	}

	private func applyLayoutAndContents() {
		guard let root = layer else { return }

		// Disable Core Animation's implicit 0.25s cross-fade animations so slider drags
		// stay instant and pixels never briefly blend to semi-transparent gray.
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		defer { CATransaction.commit() }

		let scale = currentScale
		let bounds = self.bounds
		root.contentsScale = scale

		if !currentPattern.usesPixelTile {
			gridReplicator.isHidden = true
			solidLayer.isHidden = false
			solidLayer.frame = bounds
			solidLayer.contentsScale = scale
			solidLayer.backgroundColor = CGColor(gray: 0.0, alpha: CGFloat(currentDarkness))
			return
		}

		solidLayer.isHidden = true
		gridReplicator.isHidden = false

		// Convert the 128px tile to logical points (e.g., 64pt on 2x Retina, 128pt on 1x)
		// so each image texel covers exactly one physical backing pixel.
		let tilePointSize = CGFloat(PatternGenerator.tileSize) / scale
		let cols = max(1, Int(ceil(bounds.width / tilePointSize)))
		let rows = max(1, Int(ceil(bounds.height / tilePointSize)))

		tileLayer.frame = CGRect(x: 0, y: 0, width: tilePointSize, height: tilePointSize)
		tileLayer.contentsScale = scale
		tileLayer.contents = currentTileImage

		rowReplicator.frame = bounds
		rowReplicator.contentsScale = scale
		rowReplicator.instanceCount = cols
		rowReplicator.instanceTransform = CATransform3DMakeTranslation(tilePointSize, 0, 0)

		gridReplicator.frame = bounds
		gridReplicator.contentsScale = scale
		gridReplicator.instanceCount = rows
		gridReplicator.instanceTransform = CATransform3DMakeTranslation(0, tilePointSize, 0)
	}
}

/// Non-activating, click-through full-screen panel that floats above every app, full-screen
/// Space, Dock, and menu bar without intercepting focus or input events.
@MainActor
public final class OverlayWindow: NSPanel {
	private let overlayView: OverlayView

	// Never accept focus or become key/main so active applications remain undisturbed.
	public override var canBecomeKey: Bool { false }
	public override var canBecomeMain: Bool { false }

	/// By default AppKit clamps window frames below the top menu bar (`visibleFrame`).
	/// Returning `frameRect` unchanged ensures the overlay covers 100% of the screen,
	/// including the menu bar and the region around a MacBook notch.
	public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
		frameRect
	}

	public init(screen: NSScreen) {
		let frame = screen.frame
		overlayView = OverlayView(frame: NSRect(origin: .zero, size: frame.size))

		super.init(
			contentRect: frame,
			styleMask: [.borderless, .nonactivatingPanel],
			backing: .buffered,
			defer: false
		)

		isOpaque = false
		backgroundColor = .clear
		hasShadow = false
		// Pass all pointer clicks, hovers, and scroll events straight through to underlying apps.
		ignoresMouseEvents = true
		isReleasedWhenClosed = false
		hidesOnDeactivate = false
		isFloatingPanel = true
		// Keep screenshots and screen-sharing streams clean without baked-in black dots.
		sharingType = .none
		// Screen-saver window level (1000) sits above normal apps, full-screen videos, Dock, and menu bar.
		level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
		collectionBehavior = [
			.canJoinAllSpaces,
			.fullScreenAuxiliary,
			.stationary,
			.ignoresCycle,
		]

		contentView = overlayView
		// Explicitly apply the target screen's full frame (handles negative multi-monitor origins).
		setFrame(frame, display: false)
	}

	/// Synchronizes geometry, pattern tile, and visibility for the associated `NSScreen`.
	public func update(
		for screen: NSScreen,
		pattern: DarkenPattern,
		darkness: Double,
		tileImage: CGImage?,
		visible: Bool
	) {
		let frame = screen.frame
		if self.frame != frame {
			setFrame(frame, display: false)
			overlayView.frame = NSRect(origin: .zero, size: frame.size)
		}

		overlayView.configure(
			pattern: pattern,
			darkness: darkness,
			tileImage: tileImage,
			backingScale: screen.backingScaleFactor
		)

		if visible {
			// Order in front without activating the app or stealing focus.
			orderFrontRegardless()
		} else {
			// Ordering out when off/0% avoids unnecessary WindowServer compositing work.
			orderOut(nil)
		}
	}
}
