import CoreGraphics
import Foundation

/// Available overlay dimming strategies.
public enum DarkenPattern: String, CaseIterable, Identifiable, Codable, Sendable {
	/// Seamlessly tileable 128×128 Ulichney Void-and-Cluster blue noise black pixel mask.
	/// Avoids periodic moiré interference (including on scaled Retina displays) and clumping.
	case blueNoise
	/// Deterministic random black pixel mask (zero periodic moiré, more visible grain).
	case whiteNoise
	/// 16×16 Bayer matrix ordered black pixel grid (256 uniform density levels).
	case ordered
	/// Uniform semi-transparent black tint rendered directly as a solid `CALayer`.
	case solid

	public var id: String { rawValue }

	/// Primary menu label for the pattern.
	public var title: String {
		switch self {
		case .blueNoise:
			return "Blue Noise"
		case .whiteNoise:
			return "White Noise"
		case .ordered:
			return "Ordered"
		case .solid:
			return "Solid"
		}
	}

	/// Concise menu subtitle explaining each pattern's visual characteristics.
	public var subtitle: String {
		switch self {
		case .blueNoise:
			return "Even pixels, no moiré"
		case .whiteNoise:
			return "Random pixels, no moiré"
		case .ordered:
			return "Bayer pixel grid"
		case .solid:
			return "Smooth black tint"
		}
	}

	/// `true` when rendered by tiling a binary black/transparent pixel mask image.
	public var usesPixelTile: Bool {
		self != .solid
	}
}

/// Synthesizes 128×128 RGBA pixel tiles where every pixel is strictly opaque black
/// `(0, 0, 0, 255)` or completely transparent `(0, 0, 0, 0)`.
///
/// All threshold tables are fixed permutations so increasing the darkness slider adds
/// pixels monotonically without flickering.
public enum PatternGenerator {
	/// Width and height of each generated pixel tile in physical pixels.
	public static let tileSize: Int = BlueNoiseData.tileSize
	/// Total number of pixels per tile (`128 * 128 = 16,384`).
	public static let pixelCount: Int = tileSize * tileSize
	/// Side length of the recursive Bayer ordered dithering matrix.
	public static let bayerSize: Int = 16
	/// Number of distinct Bayer threshold levels (`16 * 16 = 256`).
	public static let bayerLevels: Int = bayerSize * bayerSize

	private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
	private static let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)

	/// Precomputed deterministic Fisher-Yates permutation of `0..<pixelCount` using SplitMix64.
	/// Using a fixed rank permutation guarantees exact black-pixel coverage at every percentage
	/// and prevents noisy static flicker while dragging the slider.
	public static let whiteNoiseRanks: [UInt16] = {
		var ranks = Array(0..<UInt16(pixelCount))
		var state: UInt64 = 0x9E37_79B9_7F4A_7C15
		func nextRandom() -> UInt64 {
			state &+= 0x9E37_79B9_7F4A_7C15
			var z = state
			z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
			z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
			return z ^ (z >> 31)
		}
		for i in stride(from: pixelCount - 1, through: 1, by: -1) {
			let j = Int(nextRandom() % UInt64(i + 1))
			ranks.swapAt(i, j)
		}
		return ranks
	}()

	/// Precomputed 16×16 Bayer ordered dithering matrix (unique values `0..<256`)
	/// built recursively from the 2×2 Bayer kernel `[[0, 2], [3, 1]]`.
	/// Produces an exact 1×1 checkerboard at 50% and an exact 2×2 grid at 25% / 75%.
	public static let bayerMatrix16: [UInt8] = {
		var matrix: [[Int]] = [
			[0, 2],
			[3, 1],
		]
		var size = 2
		while size < bayerSize {
			let nextSize = size * 2
			var next = Array(repeating: Array(repeating: 0, count: nextSize), count: nextSize)
			for y in 0..<size {
				for x in 0..<size {
					let base = 4 * matrix[y][x]
					next[y][x] = base
					next[y][x + size] = base + 2
					next[y + size][x] = base + 3
					next[y + size][x + size] = base + 1
				}
			}
			matrix = next
			size = nextSize
		}
		var flat = [UInt8](repeating: 0, count: bayerLevels)
		for y in 0..<bayerSize {
			for x in 0..<bayerSize {
				flat[y * bayerSize + x] = UInt8(matrix[y][x])
			}
		}
		return flat
	}()

	/// Pre-tiled 128×128 lookup table (8×8 repetitions of `bayerMatrix16`) so inner tile
	/// generation loops remain branch-free and identical in speed to noise modes.
	private static let bayerTileRanks: [UInt8] = {
		var result = [UInt8](repeating: 0, count: pixelCount)
		let mask = bayerSize - 1
		for y in 0..<tileSize {
			let by = (y & mask) * bayerSize
			let rowOffset = y * tileSize
			for x in 0..<tileSize {
				result[rowOffset + x] = bayerMatrix16[by + (x & mask)]
			}
		}
		return result
	}()

	/// Generates a 128×128 RGBA `CGImage` for the given pattern and darkness fraction (`0.0...1.0`).
	///
	/// Every pixel is either pure opaque black `(0, 0, 0, 255)` or fully transparent `(0, 0, 0, 0)`.
	/// Returns `nil` for `.solid`, which is rendered directly by `OverlayView`'s solid color layer.
	public static func makeTileImage(pattern: DarkenPattern, darkness: Double) -> CGImage? {
		guard pattern.usesPixelTile else { return nil }

		let clamped = min(max(darkness, 0.0), 1.0)
		let byteCount = pixelCount * 4
		var data = Data(count: byteCount)

		// RGBA8888 premultipliedLast byte order is [R=0, G=0, B=0, A=255].
		// Using `UInt32(bigEndian:)` guarantees identical memory layout on all architectures.
		let blackPixel = UInt32(bigEndian: 0x0000_00FF)
		let clearPixel: UInt32 = 0

		data.withUnsafeMutableBytes { rawBuffer in
			guard let pixels = rawBuffer.bindMemory(to: UInt32.self).baseAddress else { return }

			switch pattern {
			case .blueNoise:
				let cutoff = Int((clamped * Double(BlueNoiseData.totalLevels)).rounded())
				let ranks = BlueNoiseData.ranks
				for i in 0..<pixelCount {
					pixels[i] = Int(ranks[i]) < cutoff ? blackPixel : clearPixel
				}

			case .whiteNoise:
				let cutoff = Int((clamped * Double(pixelCount)).rounded())
				let ranks = whiteNoiseRanks
				for i in 0..<pixelCount {
					pixels[i] = Int(ranks[i]) < cutoff ? blackPixel : clearPixel
				}

			case .ordered:
				let cutoff = Int((clamped * Double(bayerLevels)).rounded())
				let ranks = bayerTileRanks
				for i in 0..<pixelCount {
					pixels[i] = Int(ranks[i]) < cutoff ? blackPixel : clearPixel
				}

			case .solid:
				break
			}
		}

		guard let provider = CGDataProvider(data: data as CFData) else {
			return nil
		}

		return CGImage(
			width: tileSize,
			height: tileSize,
			bitsPerComponent: 8,
			bitsPerPixel: 32,
			bytesPerRow: tileSize * 4,
			space: colorSpace,
			bitmapInfo: bitmapInfo,
			provider: provider,
			decode: nil,
			shouldInterpolate: false,
			intent: .defaultIntent
		)
	}
}
