<p align="center">
	<img src="assets/logo.png" width="128" height="128" alt="Darken logo" />
</p>

<h1 align="center">Darken</h1>

<p align="center">
	<strong>Go darker than macOS's minimum screen brightness — system-wide.</strong><br />
	A tiny native macOS menu bar utility combining pixel-exact blue-noise dithering with a hardware red-only filter.
</p>

<p align="center">
	<a href="https://github.com/nooitaf/macos-darken/releases/latest">
		<img src="https://img.shields.io/github/v/release/nooitaf/macos-darken?style=flat-square&color=c83e3b" alt="Latest Release" />
	</a>
	<a href="https://github.com/nooitaf/macos-darken/actions/workflows/ci.yml">
		<img src="https://github.com/nooitaf/macos-darken/actions/workflows/ci.yml/badge.svg" alt="CI" />
	</a>
	<img src="https://img.shields.io/badge/macOS-13%2B%20(Universal)-1c1f2a?style=flat-square" alt="macOS 13+ Universal" />
	<img src="https://img.shields.io/badge/Swift-6-f05138?style=flat-square" alt="Swift 6" />
	<a href="LICENSE">
		<img src="https://img.shields.io/github/license/nooitaf/macos-darken?style=flat-square" alt="MIT License" />
	</a>
</p>

---

Even the lowest hardware brightness on a MacBook Air can still feel blinding in a pitch-dark room. **Darken** sits quietly in your top menu bar (right next to Wi-Fi) and dims **everything** on screen — apps, full-screen videos, Spaces, Dock, and menu bar — without requiring Accessibility or Screen Recording permissions.

```text
┌─────────────────────────────────────┐
│  [✓] Enable                35% · Red│
├─────────────────────────────────────┤
│  Darkness                       35% │
│  ☀ ──────●────────────────────── ☾  │
│                                     │
│  [✓] Red Mode        Red light only │
├─────────────────────────────────────┤
│  Pattern                            │
│  ✓  Blue Noise       Even, no moiré │
│     White Noise    Random, no moiré │
│     Ordered              Bayer grid │
│     Solid               Smooth tint │
├─────────────────────────────────────┤
│  Quit                           ⌘Q  │
└─────────────────────────────────────┘
```

## Highlights

- **Menu Bar Only** — Sun icon in the top bar (`sun.max` when off, `sun.max.fill` when active) with no Dock icon (`LSUIElement`).
- **System-Wide & Click-Through** — Covers every connected monitor, full-screen apps/videos, Spaces, Dock, and menu bar while passing all mouse and keyboard events straight through.
- **Pixel-Exact Dithering** — Tiles a single 128×128 binary black/transparent pixel mask (`~64 KB`) at 1:1 physical Retina pixels with zero idle CPU overhead.
- **Hardware Red Mode** — Zeroes out green and blue channels in each display's hardware gamma LUT so **only red light comes through** while pure black stays pitch-black.
- **Zero Permissions & Clean Screenshots** — Needs no privacy permissions and excludes itself from screenshots and screen shares (`sharingType = .none`).
- **Built-In Safety** — Darkness is capped at **90%** so you can never accidentally black out your screen, and quitting (or `Ctrl+C` / `SIGTERM`) always restores normal ColorSync gamma tables.

## Installation

### Download Prebuilt App (Recommended)

1. Grab the latest **`.dmg`** (or **`.zip`**) from [**GitHub Releases**](https://github.com/nooitaf/macos-darken/releases/latest) (Universal binary for **Apple Silicon** & **Intel**, macOS 13+).
2. Drag **`Darken.app`** into **`/Applications`**.
3. Because releases are ad-hoc signed without a paid Apple Developer ID, clear the macOS quarantine flag once:

   ```bash
   xattr -cr /Applications/Darken.app
   ```

4. Launch **Darken** and click the sun icon in your menu bar.

> **Start at Login:** Add **Darken** under **System Settings → General → Login Items & Extensions**.

### Build from Source

Requires **macOS 13+** and Swift Command Line Tools (no full Xcode install needed to build):

```bash
git clone git@github.com:nooitaf/macos-darken.git
cd macos-darken

# Build and launch build/Darken.app
make run

# Or install directly into /Applications/Darken.app
make install
```

Other handy targets:

```bash
make build            # Build native release build/Darken.app
make build-universal  # Build universal (arm64 + x86_64) build/Darken.app
make package          # Build universal .dmg, .zip, and SHA256SUMS.txt in dist/
make test             # Run unit tests
swift run             # Run directly from source without bundling
```

## Patterns & How It Works

### Pixel-Exact Dithering Overlay

Instead of allocating a full-screen 20+ MB bitmap, Darken synthesizes one `128×128` RGBA `CGImage` whose pixels are strictly opaque black `(0, 0, 0, 255)` or transparent `(0, 0, 0, 0)`, then tiles it across each screen with two nested `CAReplicatorLayer`s using `.nearest` filtering matched to `NSScreen.backingScaleFactor`.

| Pattern | Algorithm | Visual Behavior |
| --- | --- | --- |
| **Blue Noise** *(default)* | 128×128 toroidal Ulichney Void-and-Cluster (`60.2×` high/low power ratio) | Evenly dispersed pixels, no clumping, **no moiré** — even on scaled Retina displays |
| **White Noise** | Deterministic SplitMix64 Fisher-Yates permutation | Random pixels, no moiré, flicker-free slider updates |
| **Ordered** | Recursive 16×16 Bayer matrix (`256` steps; 1×1 checkerboard at `50%`) | Geometric grid; ultra-crisp at native 2:1 scaling, may show moiré on scaled displays |
| **Solid** | Uniform translucent black `CALayer` | Smooth alpha tint for direct comparison |

**Why Blue Noise?** Modern Retina MacBook Airs default to a scaled framebuffer (e.g., `1470×956` logical → `2940×1912` backing → hardware-downscaled to `2560×1664`). A periodic grid (**Ordered**) resampled at a non-integer ratio creates subtle moiré waves, whereas **Blue Noise** has an isotropic high-frequency spectrum with no periodic spikes.

### Hardware Red Mode (`RedFilterController`)

Rather than painting a translucent red tint (which turns black backgrounds into glowing dark red), **Red Mode** reads each online display's current red gamma curve via `CGGetDisplayTransferByTable` and writes `(red, 0, 0)` via `CGSetDisplayTransferByTable` (falling back to `CGSetDisplayTransferByFormula`). Every pixel `(R, G, B)` — including the mouse cursor and full-screen video — becomes `(R, 0, 0)`. Turning Red Mode off, unchecking **Enable**, or quitting calls `CGDisplayRestoreColorSyncSettings()` to restore your exact ICC profile, Night Shift, and True Tone state.

## Releases & Versioning

Releases are automated with [`.github/workflows/release.yml`](.github/workflows/release.yml) whenever [`VERSION`](VERSION) changes on `main`:

```bash
echo "1.1.0" > VERSION
git add VERSION
git commit -m "Release v1.1.0"
git push origin main
```

When `VERSION` is updated on `main`, GitHub Actions automatically:
1. Validates the semantic version and skips cleanly if tag `vX.Y.Z` already exists.
2. Runs the full Swift test suite (`swift test`).
3. Builds a Universal (`arm64` + `x86_64`) `Darken.app` stamped with the new version and verifies its code signature and `Info.plist`.
4. Packages `Darken-vX.Y.Z-macos-universal.dmg`, `Darken-vX.Y.Z-macos-universal.zip`, and `SHA256SUMS.txt`.
5. Tags `vX.Y.Z` and publishes a GitHub Release with auto-generated release notes (automatically marked as a pre-release if `VERSION` contains a suffix like `-beta.1`).

## Project Structure

```text
.
├── .github/workflows/
│   ├── ci.yml                           # Build & test on pushes and pull requests
│   └── release.yml                      # Auto-release universal .dmg/.zip on VERSION change
├── VERSION                              # Single source of truth for app & release version
├── assets/
│   ├── logo.png                         # 512×512 squircle logo
│   └── AppIcon.icns                     # Multi-resolution macOS app icon
├── Sources/
│   ├── DarkenCore/
│   │   ├── BlueNoiseData.swift          # Embedded 128×128 Void-and-Cluster rank table
│   │   ├── PatternGenerator.swift       # Blue Noise, White Noise, 16×16 Bayer, Solid
│   │   ├── OverlayWindow.swift          # Click-through NSPanel + CAReplicatorLayer tiler
│   │   ├── RedFilterController.swift    # Hardware CoreGraphics red-only gamma LUT filter
│   │   ├── DarkenController.swift       # App state, persistence, screen/sleep observers
│   │   └── MenuPopoverView.swift        # Native SwiftUI MenuBarExtra UI
│   └── MacOSDarken/
│       └── MacOSDarkenApp.swift         # @main entry point & signal-safe teardown
├── Tests/
│   └── DarkenCoreTests/
│       └── PatternGeneratorTests.swift  # Pixel, Retina tiling, red LUT & state tests
└── scripts/
    ├── generate_blue_noise.py           # Reproducible Void-and-Cluster generator (NumPy)
    ├── generate_icon.swift              # Builds logo.png and AppIcon.icns from artwork
    ├── build_app.sh                     # Native/universal release build, Info.plist & signing
    └── package_release.sh               # Packages .dmg, .zip, and SHA256SUMS.txt
```

## Regenerating Assets

```bash
# Regenerate the 128×128 Void-and-Cluster blue noise table (requires Python 3 + NumPy)
python3 scripts/generate_blue_noise.py

# Regenerate logo.png and AppIcon.icns from a square source image
swift scripts/generate_icon.swift path/to/source.png assets/logo.png assets/AppIcon.icns
```

## AI Disclosure

This project — including the Swift codebase, unit tests, blue-noise generator script, app icon artwork, GitHub Actions workflows, and documentation — was written and generated with the assistance of AI (Google Antigravity / Gemini), guided, reviewed, and tested on hardware by the repository author.

## License

Released under the [MIT License](LICENSE).
