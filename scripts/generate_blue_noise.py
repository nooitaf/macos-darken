#!/usr/bin/env python3
"""Generate a seamlessly tileable 128x128 Ulichney Void-and-Cluster blue noise table.

Implements Robert Ulichney's 1993 Void-and-Cluster algorithm on a toroidal grid so the
resulting 128x128 rank map wraps seamlessly across tile edges with strong low-frequency
suppression (blue-noise spectrum). Writes Sources/DarkenCore/BlueNoiseData.swift.
"""

import base64
import pathlib
import textwrap
import numpy as np


def make_gaussian_kernel(size: int, sigma: float = 1.5) -> np.ndarray:
	"""Build a toroidal Gaussian energy kernel centered at (0, 0)."""
	coords = np.arange(size)
	# Wrap-around distance ensures seamless tiling across left/right and top/bottom edges.
	dist = np.minimum(coords, size - coords).astype(np.float64)
	d2 = dist[:, None] ** 2 + dist[None, :] ** 2
	return np.exp(-d2 / (2.0 * sigma * sigma))


def add_shifted_kernel(energy: np.ndarray, kernel: np.ndarray, y: int, x: int, sign: float) -> None:
	"""Incrementally add or subtract `kernel` shifted toroidally to (y, x) without allocations."""
	size = energy.shape[0]
	ys1 = size - y
	xs1 = size - x
	if sign > 0:
		energy[y:, x:] += kernel[:ys1, :xs1]
		if x > 0:
			energy[y:, :x] += kernel[:ys1, xs1:]
		if y > 0:
			energy[:y, x:] += kernel[ys1:, :xs1]
		if y > 0 and x > 0:
			energy[:y, :x] += kernel[ys1:, xs1:]
	else:
		energy[y:, x:] -= kernel[:ys1, :xs1]
		if x > 0:
			energy[y:, :x] -= kernel[:ys1, xs1:]
		if y > 0:
			energy[:y, x:] -= kernel[ys1:, :xs1]
		if y > 0 and x > 0:
			energy[:y, :x] -= kernel[ys1:, xs1:]


def generate_blue_noise(size: int = 128, sigma: float = 1.5, seed: int = 42) -> np.ndarray:
	"""Run Ulichney's 4-phase Void-and-Cluster algorithm to assign unique ranks 0..<(size^2)."""
	rng = np.random.default_rng(seed)
	total = size * size
	# Start with Ulichney's recommended 10% minority density for the initial prototype pattern.
	initial_ones = int(round(0.1 * total))
	kernel = make_gaussian_kernel(size, sigma)

	# Phase 0: Relax random 10% binary mask into an evenly dispersed blue-noise prototype.
	pattern = np.zeros((size, size), dtype=np.bool_)
	indices = rng.choice(total, size=initial_ones, replace=False)
	pattern.flat[indices] = True

	energy = np.zeros((size, size), dtype=np.float64)
	for idx in indices:
		y, x = divmod(int(idx), size)
		add_shifted_kernel(energy, kernel, y, x, 1.0)

	# Repeatedly move the tightest cluster pixel into the largest void until convergence.
	while True:
		cluster_energy = np.where(pattern, energy, -np.inf)
		c_idx = int(np.argmax(cluster_energy))
		cy, cx = divmod(c_idx, size)

		pattern[cy, cx] = False
		add_shifted_kernel(energy, kernel, cy, cx, -1.0)

		void_energy = np.where(~pattern, energy, np.inf)
		v_idx = int(np.argmin(void_energy))
		vy, vx = divmod(v_idx, size)

		pattern[vy, vx] = True
		add_shifted_kernel(energy, kernel, vy, vx, 1.0)

		if c_idx == v_idx:
			break

	ranks = np.empty((size, size), dtype=np.uint16)

	# Phase 1: Assign ranks (initial_ones - 1) down to 0 by thinning the tightest clusters of 1s.
	p1 = pattern.copy()
	e1 = energy.copy()
	for rank in range(initial_ones - 1, -1, -1):
		c_idx = int(np.argmax(np.where(p1, e1, -np.inf)))
		cy, cx = divmod(c_idx, size)
		p1[cy, cx] = False
		add_shifted_kernel(e1, kernel, cy, cx, -1.0)
		ranks[cy, cx] = rank

	# Phase 2: Assign ranks initial_ones .. (total // 2 - 1) by filling the largest voids.
	p2 = pattern.copy()
	e2 = energy.copy()
	half = total // 2
	for rank in range(initial_ones, half):
		v_idx = int(np.argmin(np.where(~p2, e2, np.inf)))
		vy, vx = divmod(v_idx, size)
		p2[vy, vx] = True
		add_shifted_kernel(e2, kernel, vy, vx, 1.0)
		ranks[vy, vx] = rank

	# Phase 3: Above 50% density, 0s become the minority pixels — rank them by removing
	# the tightest clusters of 0s so high darkness levels (60%..90%) stay clump-free too.
	zeros_mask = ~p2
	total_kernel_sum = float(np.sum(kernel))
	e3 = total_kernel_sum - e2
	for rank in range(half, total):
		c_idx = int(np.argmax(np.where(zeros_mask, e3, -np.inf)))
		cy, cx = divmod(c_idx, size)
		zeros_mask[cy, cx] = False
		add_shifted_kernel(e3, kernel, cy, cx, -1.0)
		ranks[cy, cx] = rank

	return ranks


def verify_blue_noise(ranks: np.ndarray) -> None:
	"""Assert permutation completeness and strong blue-noise spectral power suppression."""
	size = ranks.shape[0]
	total = size * size
	assert np.array_equal(np.sort(ranks.ravel()), np.arange(total, dtype=np.uint16))

	binary = (ranks < (total // 2)).astype(np.float64) - 0.5
	power = np.abs(np.fft.fftshift(np.fft.fft2(binary))) ** 2
	cy, cx = size // 2, size // 2
	yy, xx = np.ogrid[:size, :size]
	r = np.hypot(yy - cy, xx - cx)
	low_freq = float(np.mean(power[(r > 0) & (r <= size * 0.15)]))
	high_freq = float(np.mean(power[(r >= size * 0.35) & (r <= size * 0.5)]))
	ratio = high_freq / max(low_freq, 1e-12)
	print(f"Verified {size}x{size} blue noise: high/low frequency power ratio = {ratio:.1f}x")
	assert ratio > 10.0, f"Expected strong blue-noise suppression, got ratio={ratio:.2f}"


def write_swift_file(ranks: np.ndarray, output_path: pathlib.Path) -> None:
	"""Serialize the rank array as little-endian UInt16 base64 inside BlueNoiseData.swift."""
	size = ranks.shape[0]
	raw_bytes = ranks.astype("<u2").tobytes()
	encoded = base64.b64encode(raw_bytes).decode("ascii")
	wrapped = ",\n".join(f'\t\t"{line}"' for line in textwrap.wrap(encoded, 80))

	swift = f"""// Generated by scripts/generate_blue_noise.py — do not edit by hand.
// Seamlessly tileable {size}x{size} Ulichney Void-and-Cluster blue noise threshold table.

import Foundation

enum BlueNoiseData {{
\tstatic let tileSize: Int = {size}
\tstatic let totalLevels: Int = {size * size}

\t/// Row-major {size}x{size} array of unique threshold ranks in 0..<{size * size}.
\tstatic let ranks: [UInt16] = {{
\t\tlet base64 = [
{wrapped}
\t\t].joined()
\t\tguard let data = Data(base64Encoded: base64) else {{
\t\t\tfatalError("Failed to decode embedded blue noise table.")
\t\t}}
\t\tlet count = tileSize * tileSize
\t\tprecondition(data.count == count * MemoryLayout<UInt16>.size)
\t\tvar result = [UInt16](repeating: 0, count: count)
\t\tdata.withUnsafeBytes {{ raw in
\t\t\tfor i in 0..<count {{
\t\t\t\tlet lo = UInt16(raw[i * 2])
\t\t\t\tlet hi = UInt16(raw[i * 2 + 1])
\t\t\t\tresult[i] = lo | (hi << 8)
\t\t\t}}
\t\t}}
\t\treturn result
\t}}()
}}
"""
	output_path.parent.mkdir(parents=True, exist_ok=True)
	output_path.write_text(swift, encoding="utf-8")
	print(f"Wrote {output_path} ({len(swift)} bytes)")


def main() -> None:
	ranks = generate_blue_noise(size=128, sigma=1.5, seed=42)
	verify_blue_noise(ranks)
	repo_root = pathlib.Path(__file__).resolve().parent.parent
	write_swift_file(ranks, repo_root / "Sources" / "DarkenCore" / "BlueNoiseData.swift")


if __name__ == "__main__":
	main()
