import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import DarkenCore

/// Renders a `CGImage` into a raw RGBA8888 byte buffer without interpolation for exact inspection.
private func readRGBA(_ image: CGImage) -> [UInt8] {
	let width = image.width
	let height = image.height
	var bytes = [UInt8](repeating: 0, count: width * height * 4)
	let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
	let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
	bytes.withUnsafeMutableBytes { raw in
		guard let ctx = CGContext(
			data: raw.baseAddress,
			width: width,
			height: height,
			bitsPerComponent: 8,
			bytesPerRow: width * 4,
			space: colorSpace,
			bitmapInfo: bitmapInfo
		) else {
			fatalError("Failed to create CGContext")
		}
		ctx.interpolationQuality = .none
		ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
	}
	return bytes
}

@Test("Blue noise table is a complete permutation of 0..<16384")
func blueNoiseTableIntegrity() {
	let ranks = BlueNoiseData.ranks
	#expect(ranks.count == 128 * 128)
	let sorted = ranks.sorted()
	for i in 0..<sorted.count {
		#expect(Int(sorted[i]) == i)
	}
}

@Test("White noise table is a complete permutation of 0..<16384")
func whiteNoiseTableIntegrity() {
	let ranks = PatternGenerator.whiteNoiseRanks
	#expect(ranks.count == 128 * 128)
	let sorted = ranks.sorted()
	for i in 0..<sorted.count {
		#expect(Int(sorted[i]) == i)
	}
}

@Test("Bayer 16x16 matrix is a complete permutation and forms checkerboard at 50%")
func bayerMatrixIntegrity() throws {
	let bayer = PatternGenerator.bayerMatrix16
	#expect(bayer.count == 256)
	let sorted = bayer.sorted()
	for i in 0..<256 {
		#expect(Int(sorted[i]) == i)
	}

	let image = try #require(PatternGenerator.makeTileImage(pattern: .ordered, darkness: 0.5))
	let rgba = readRGBA(image)
	let size = image.width
	for y in 0..<size {
		for x in 0..<size {
			let idx = (y * size + x) * 4
			let alpha = rgba[idx + 3]
			let expectedBlack = (x + y) % 2 == 0
			#expect(alpha == (expectedBlack ? 255 : 0))
		}
	}
}

@Test("Pixel patterns only produce pure black or pure transparent pixels with exact coverage")
func pixelExactnessAndCoverage() throws {
	let testLevels: [Double] = [0.0, 0.1, 0.25, 0.5, 0.75, 0.9]
	for pattern in [DarkenPattern.blueNoise, .whiteNoise, .ordered] {
		for level in testLevels {
			let image = try #require(PatternGenerator.makeTileImage(pattern: pattern, darkness: level))
			#expect(image.width == 128)
			#expect(image.height == 128)

			let rgba = readRGBA(image)
			var blackCount = 0
			let total = image.width * image.height
			for i in 0..<total {
				let r = rgba[i * 4]
				let g = rgba[i * 4 + 1]
				let b = rgba[i * 4 + 2]
				let a = rgba[i * 4 + 3]
				#expect(r == 0 && g == 0 && b == 0)
				#expect(a == 0 || a == 255)
				if a == 255 {
					blackCount += 1
				}
			}

			let ratio = Double(blackCount) / Double(total)
			#expect(abs(ratio - level) < 0.005)
		}
	}

	#expect(PatternGenerator.makeTileImage(pattern: .solid, darkness: 0.5) == nil)
}

@Test("Increasing darkness monotonically activates pixels without flicker")
func monotonicActivation() throws {
	for pattern in [DarkenPattern.blueNoise, .whiteNoise, .ordered] {
		let img25 = try #require(PatternGenerator.makeTileImage(pattern: pattern, darkness: 0.25))
		let img50 = try #require(PatternGenerator.makeTileImage(pattern: pattern, darkness: 0.50))
		let img75 = try #require(PatternGenerator.makeTileImage(pattern: pattern, darkness: 0.75))

		let p25 = readRGBA(img25)
		let p50 = readRGBA(img50)
		let p75 = readRGBA(img75)

		for i in 0..<(128 * 128) {
			let a25 = p25[i * 4 + 3]
			let a50 = p50[i * 4 + 3]
			let a75 = p75[i * 4 + 3]
			if a25 == 255 {
				#expect(a50 == 255)
			}
			if a50 == 255 {
				#expect(a75 == 255)
			}
		}
	}
}

@Test("OverlayView CAReplicatorLayer renders 1:1 physical Retina pixels with zero seams")
@MainActor
func overlayViewRetinaTiling() throws {
	let scale: CGFloat = 2.0
	let pointWidth: CGFloat = 200.0
	let pointHeight: CGFloat = 150.0
	let pixelWidth = Int(pointWidth * scale)
	let pixelHeight = Int(pointHeight * scale)

	let view = OverlayView(frame: NSRect(x: 0, y: 0, width: pointWidth, height: pointHeight))
	let orderedTile = try #require(PatternGenerator.makeTileImage(pattern: .ordered, darkness: 0.5))
	view.configure(pattern: .ordered, darkness: 0.5, tileImage: orderedTile, backingScale: scale)

	let layer = try #require(view.layer)
	var bytes = [UInt8](repeating: 0, count: pixelWidth * pixelHeight * 4)
	let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
	bytes.withUnsafeMutableBytes { raw in
		guard let ctx = CGContext(
			data: raw.baseAddress,
			width: pixelWidth,
			height: pixelHeight,
			bitsPerComponent: 8,
			bytesPerRow: pixelWidth * 4,
			space: colorSpace,
			bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		) else {
			fatalError("Failed to create CGContext")
		}
		ctx.scaleBy(x: scale, y: scale)
		layer.render(in: ctx)
	}

	var blackCount = 0
	for y in 0..<pixelHeight {
		for x in 0..<pixelWidth {
			let idx = (y * pixelWidth + x) * 4
			let r = bytes[idx]
			let g = bytes[idx + 1]
			let b = bytes[idx + 2]
			let a = bytes[idx + 3]
			#expect(r == 0 && g == 0 && b == 0)
			#expect(a == 0 || a == 255)
			if a == 255 {
				blackCount += 1
			}
			// Across the entire 400x300 Retina surface (multiple 128px tiles),
			// neighboring pixels must strictly alternate in a 1x1 checkerboard.
			if x > 0 {
				let leftAlpha = bytes[(y * pixelWidth + (x - 1)) * 4 + 3]
				#expect(a != leftAlpha)
			}
			if y > 0 {
				let aboveAlpha = bytes[((y - 1) * pixelWidth + x) * 4 + 3]
				#expect(a != aboveAlpha)
			}
		}
	}
	#expect(blackCount == (pixelWidth * pixelHeight) / 2)

	// Verify solid mode renders uniform semi-transparent black.
	view.configure(pattern: .solid, darkness: 0.5, tileImage: nil, backingScale: scale)
	var solidBytes = [UInt8](repeating: 0, count: pixelWidth * pixelHeight * 4)
	solidBytes.withUnsafeMutableBytes { raw in
		guard let ctx = CGContext(
			data: raw.baseAddress,
			width: pixelWidth,
			height: pixelHeight,
			bitsPerComponent: 8,
			bytesPerRow: pixelWidth * 4,
			space: colorSpace,
			bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
		) else {
			fatalError("Failed to create CGContext")
		}
		ctx.scaleBy(x: scale, y: scale)
		layer.render(in: ctx)
	}
	let sampleAlpha = solidBytes[3]
	#expect(sampleAlpha >= 126 && sampleAlpha <= 129)
}

@Test("RedFilterController preserves red LUT while zeroing green and blue channels")
@MainActor
func redFilterTables() {
	let sampleRed: [CGGammaValue] = [0.0, 0.25, 0.5, 0.75, 1.0]
	let tables = RedFilterController.makeRedOnlyTables(preservingRed: sampleRed)
	#expect(tables.red == sampleRed)
	#expect(tables.green == [0.0, 0.0, 0.0, 0.0, 0.0])
	#expect(tables.blue == [0.0, 0.0, 0.0, 0.0, 0.0])
}

@Test("DarkenController clamps darkness, manages red mode, persists preferences, and updates status")
@MainActor
func controllerStateAndPersistence() throws {
	let suiteName = "com.local.macos-darken.tests.\(UUID().uuidString)"
	let defaults = try #require(UserDefaults(suiteName: suiteName))
	defer { defaults.removePersistentDomain(forName: suiteName) }

	let controller = DarkenController(defaults: defaults)
	#expect(controller.isEnabled == true)
	#expect(controller.darkness == DarkenController.defaultDarkness)
	#expect(controller.pattern == .blueNoise)
	#expect(controller.isRedModeEnabled == false)
	#expect(controller.statusBarSymbolName == "sun.max.fill")
	#expect(controller.statusSummary == "35%")

	// Clamping safety checks.
	controller.darkness = 1.0
	#expect(controller.darkness == DarkenController.maxDarkness)
	controller.darkness = -0.5
	#expect(controller.darkness == 0.0)
	#expect(controller.isEffectivelyActive == false)
	#expect(controller.statusBarSymbolName == "sun.max")
	#expect(controller.statusSummary == "Off")
	controller.darkness = .nan
	#expect(controller.darkness == 0.0)

	// Red mode alone at 0% darkness keeps controller active with "Red" status.
	controller.setRedModeFromUser(true)
	#expect(controller.isRedFilterActive == true)
	#expect(controller.isOverlayVisible == false)
	#expect(controller.isEffectivelyActive == true)
	#expect(controller.statusBarSymbolName == "sun.max.fill")
	#expect(controller.statusSummary == "Red")

	// Combined darkness + red mode shows both in statusSummary.
	controller.darkness = 0.6
	#expect(controller.statusSummary == "60% · Red")

	// Disabling preserves darkness and red mode while pausing effects.
	controller.isEnabled = false
	#expect(controller.darkness == 0.6)
	#expect(controller.isRedModeEnabled == true)
	#expect(controller.isEffectivelyActive == false)
	#expect(controller.statusSummary == "Off")
	#expect(controller.statusBarSymbolName == "sun.max")

	// Re-enabling via slider or red mode restores active status immediately.
	controller.setDarknessFromSlider(0.75)
	#expect(controller.isEnabled == true)
	#expect(controller.darkness == 0.75)
	#expect(controller.statusSummary == "75% · Red")

	controller.pattern = .ordered

	// Verify persistence across instances.
	let restored = DarkenController(defaults: defaults)
	#expect(restored.isEnabled == true)
	#expect(restored.darkness == 0.75)
	#expect(restored.pattern == .ordered)
	#expect(restored.isRedModeEnabled == true)
}
