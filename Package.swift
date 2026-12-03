// swift-tools-version: 6.0

import PackageDescription

let package = Package(
	name: "MacOSDarken",
	platforms: [
		.macOS(.v13),
	],
	products: [
		.executable(name: "Darken", targets: ["MacOSDarken"]),
	],
	targets: [
		.target(
			name: "DarkenCore",
			path: "Sources/DarkenCore"
		),
		.executableTarget(
			name: "MacOSDarken",
			dependencies: ["DarkenCore"],
			path: "Sources/MacOSDarken"
		),
		.testTarget(
			name: "DarkenCoreTests",
			dependencies: ["DarkenCore"],
			path: "Tests/DarkenCoreTests"
		),
	]
)
