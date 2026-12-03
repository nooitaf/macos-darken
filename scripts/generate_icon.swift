#!/usr/bin/env swift
// Generates assets/logo.png (for README) and assets/AppIcon.icns (for Darken.app)
// from a square source artwork image using macOS HIG squircle geometry and iconutil.

import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 4 else {
	fputs("Usage: generate_icon.swift <source-image> <output-logo.png> <output-AppIcon.icns>\n", stderr)
	exit(1)
}

let sourcePath = CommandLine.arguments[1]
let logoPath = CommandLine.arguments[2]
let icnsPath = CommandLine.arguments[3]

guard let nsImage = NSImage(contentsOfFile: sourcePath),
      let cgSource = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
	fputs("Error: could not load source image at \(sourcePath)\n", stderr)
	exit(1)
}

/// Builds a smooth macOS continuous-curve squircle (superellipse n ≈ 5) inside `rect`.
func makeSquirclePath(in rect: CGRect, steps: Int = 256) -> CGPath {
	let path = CGMutablePath()
	let cx = rect.midX
	let cy = rect.midY
	let rx = rect.width * 0.5
	let ry = rect.height * 0.5
	let exponent = 2.0 / 5.0

	for i in 0...steps {
		let theta = (Double(i) / Double(steps)) * 2.0 * Double.pi
		let cosT = cos(theta)
		let sinT = sin(theta)
		let x = cx + CGFloat(copysign(pow(abs(cosT), exponent), cosT)) * rx
		let y = cy + CGFloat(copysign(pow(abs(sinT), exponent), sinT)) * ry
		if i == 0 {
			path.move(to: CGPoint(x: x, y: y))
		} else {
			path.addLine(to: CGPoint(x: x, y: y))
		}
	}
	path.closeSubpath()
	return path
}

/// Renders the source artwork masked into a macOS HIG squircle with subtle depth and rim highlight.
func renderIconPNG(size: Int, paddingRatio: CGFloat, includeShadow: Bool, to outputURL: URL) throws {
	let s = CGFloat(size)
	let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
	guard let ctx = CGContext(
		data: nil,
		width: size,
		height: size,
		bitsPerComponent: 8,
		bytesPerRow: 0,
		space: colorSpace,
		bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
	) else {
		throw NSError(domain: "generate_icon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create CGContext"])
	}

	ctx.interpolationQuality = .high
	ctx.setAllowsAntialiasing(true)
	ctx.setShouldAntialias(true)

	let inset = s * paddingRatio
	let iconRect = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
	let squircle = makeSquirclePath(in: iconRect)

	// Soft Apple-style drop shadow behind the squircle.
	if includeShadow && size >= 32 {
		ctx.saveGState()
		ctx.setShadow(
			offset: CGSize(width: 0, height: -s * 0.015),
			blur: s * 0.032,
			color: CGColor(gray: 0.0, alpha: 0.42)
		)
		ctx.addPath(squircle)
		ctx.setFillColor(CGColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 1.0))
		ctx.fillPath()
		ctx.restoreGState()
	}

	// Clip and draw the artwork into the squircle.
	ctx.saveGState()
	ctx.addPath(squircle)
	ctx.clip()
	ctx.draw(cgSource, in: iconRect)

	// Subtle inner rim highlight for crisp separation against dark backgrounds.
	ctx.addPath(squircle)
	ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.12))
	ctx.setLineWidth(max(1.0, s * 0.004))
	ctx.strokePath()
	ctx.restoreGState()

	guard let rendered = ctx.makeImage() else {
		throw NSError(domain: "generate_icon", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create CGImage"])
	}

	let rep = NSBitmapImageRep(cgImage: rendered)
	guard let pngData = rep.representation(using: .png, properties: [:]) else {
		throw NSError(domain: "generate_icon", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
	}
	try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
	try pngData.write(to: outputURL)
}

// 1. Render tight-margin 512x512 README logo PNG.
try renderIconPNG(
	size: 512,
	paddingRatio: 0.045,
	includeShadow: true,
	to: URL(fileURLWithPath: logoPath)
)

// 2. Render full macOS .iconset with standard Apple HIG ~10% outer padding, then compile with iconutil.
let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("Darken-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempDir) }

let iconSpecs: [(String, Int)] = [
	("icon_16x16.png", 16),
	("icon_16x16@2x.png", 32),
	("icon_32x32.png", 32),
	("icon_32x32@2x.png", 64),
	("icon_128x128.png", 128),
	("icon_128x128@2x.png", 256),
	("icon_256x256.png", 256),
	("icon_256x256@2x.png", 512),
	("icon_512x512.png", 512),
	("icon_512x512@2x.png", 1024),
]

for (filename, px) in iconSpecs {
	try renderIconPNG(
		size: px,
		paddingRatio: 0.0975,
		includeShadow: true,
		to: tempDir.appendingPathComponent(filename)
	)
}

let icnsURL = URL(fileURLWithPath: icnsPath)
try FileManager.default.createDirectory(at: icnsURL.deletingLastPathComponent(), withIntermediateDirectories: true)

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", tempDir.path, "-o", icnsURL.path]
try process.run()
process.waitUntilExit()

guard process.terminationStatus == 0 else {
	fputs("Error: iconutil failed with exit code \(process.terminationStatus)\n", stderr)
	exit(process.terminationStatus)
}

print("Generated \(logoPath) and \(icnsPath)")
