// The noise field of turbulence and of the Noise module: Godot 4.5's ParticleProcessMaterial noise
// (scene/resources/particle_process_material.cpp at 4.5-stable: `noise` 414-445, `noise_3x`
// 449-455, `curl_3d` 457-472, `get_noise_direction` 474-481) on FastNoiseLite's integer lattice
// hash. Godot's `grad` hashes a corner by `fract` of float dot products; its error grows with the
// coordinate and `noise_3x` keeps two sheets at w = +-3547.8, so a CPU and a GPU gave directions
// 0.55 apart (unit vectors, measured on Metal; ledger
// ~/metascript/.wt/traces/void-particles/gpu-executor.md R8-R12, the person chose this 2026-12-21).
// Here a corner is hashed as FastNoiseLite does (GLSL/FastNoiseLite.glsl:341-357 @785f37a), the
// sheets differ by a salt as FastNoiseLite's fields differ by seed, and the part of the input that
// grows with time arrives as a NoiseDrift split on the CPU in float64, as FastNoiseLite meets large
// inputs with doubles (C/FastNoiseLite.h:55). The skew, quintic fade, central differences and
// Godot's axes (Y up, right handed) are Godot's.
// `get_noise_direction`'s last line (cpp:479, `mix(0.9 * n, n, strength - 9.0)`) only scales the
// direction by 0.1 * strength, and both uses normalize it again (cpp:1050, 1052), so it is dropped.
// Written in the shader vocabulary, so the CPU simulation and a GPU kernel run the same functions.

import { Vec3, vec3 } from "../math/math3d";
import { BATCH, pcgHash } from "./curve";
import { Vec3f, Vec4f, floor, sqrt, vec2i, vec2u, vec3f, vec4f } from "../shader/std";

const PRIME_X: uint32 = 501125321;
const PRIME_Y: uint32 = 1136930381;
const PRIME_Z: uint32 = 1720413743;
const PRIME_W: uint32 = 1066037191;
const SHEET_SALT_1: uint32 = 0x68E31DA4;
const SHEET_SALT_2: uint32 = 0xB5297A4D;
// A lattice coordinate is hashed modulo 2^16, so a drift's whole cells fit a float exactly.
const LATTICE_MASK: uint32 = 0xFFFF;
const LATTICE_PERIOD: float64 = 65536.0;
// A hash byte to [-1, 1].
const BYTE_UNIT: float32 = 0.00784313725490196;

// The offset of a drifting field in the skewed lattice: its whole cells modulo 2^16 and the rest
// in [0, 1). Built on the CPU by noiseDrift, the same for every sample of a step.
export struct NoiseDrift {
	cell: Vec4f;
	fraction: Vec4f;
}

@inline function fade(d: float32): float32 {
	const inner: float32 = d * 6.0 - 15.0;
	const middle: float32 = d * inner + 10.0;
	return d * d * d * middle;
}

@inline function bitsOf(v: float32): uint32 {
	return vec2u(vec2i(v as int32, 0)).x;
}

// A cell's corners along each axis, primed: the coordinate and the one after it, both modulo 2^16.
struct PrimedCell {
	x0: uint32;
	x1: uint32;
	y0: uint32;
	y1: uint32;
	z0: uint32;
	z1: uint32;
	w0: uint32;
	w1: uint32;
}

@inline function primed(cell: Vec4f, drift: NoiseDrift, salt: uint32): PrimedCell {
	const x: uint32 = (bitsOf(cell.x) + bitsOf(drift.cell.x)) & LATTICE_MASK;
	const y: uint32 = (bitsOf(cell.y) + bitsOf(drift.cell.y)) & LATTICE_MASK;
	const z: uint32 = (bitsOf(cell.z) + bitsOf(drift.cell.z)) & LATTICE_MASK;
	const w: uint32 = (bitsOf(cell.w) + bitsOf(drift.cell.w)) & LATTICE_MASK;
	const px: uint32 = x * PRIME_X;
	const py: uint32 = y * PRIME_Y;
	const pz: uint32 = z * PRIME_Z;
	const pw: uint32 = w * PRIME_W;
	return {
		x0: px ^ salt, x1: (x == LATTICE_MASK ? 0 : px + PRIME_X) ^ salt,
		y0: py, y1: y == LATTICE_MASK ? 0 : py + PRIME_Y,
		z0: pz, z1: z == LATTICE_MASK ? 0 : pz + PRIME_Z,
		w0: pw, w1: w == LATTICE_MASK ? 0 : pw + PRIME_W,
	};
}

// The gradient of corner `i` (offset (i & 1, i >> 1 & 1, i >> 2 & 1, i >> 3 & 1)): one byte of the
// corner's hash per component.
@inline function cornerGradient(c: PrimedCell, i: int32): Vec4f {
	const h: uint32 = pcgHash(((i & 1) != 0 ? c.x1 : c.x0) ^ (((i >> 1) & 1) != 0 ? c.y1 : c.y0) ^
		(((i >> 2) & 1) != 0 ? c.z1 : c.z0) ^ (((i >> 3) & 1) != 0 ? c.w1 : c.w0));
	return vec4f(
		((h & 255) as float32) * BYTE_UNIT - 1.0,
		(((h >> 8) & 255) as float32) * BYTE_UNIT - 1.0,
		(((h >> 16) & 255) as float32) * BYTE_UNIT - 1.0,
		((h >> 24) as float32) * BYTE_UNIT - 1.0,
	);
}

// The skewed point of `noise(vec4)` plus the drift's fraction; its floor is the cell the sample
// reads, counted from the drift's whole cells.
@inline function skewed(c: Vec4f, drift: NoiseDrift): Vec4f {
	const skew: float32 = c.x * -0.1666667 + c.y * -0.1666667 + c.z * -0.1666667 + c.w * -0.5;
	return vec4f(
		c.x + skew + drift.fraction.x,
		c.y + skew + drift.fraction.y,
		c.z + skew + drift.fraction.z,
		c.x * 0.5 + c.y * 0.5 + c.z * 0.5 + c.w * 0.5 + drift.fraction.w,
	);
}

@inline function cellOf(s: Vec4f): Vec4f {
	return vec4f(floor(s.x), floor(s.y), floor(s.z), floor(s.w));
}

// Corner `i`'s share of a sample at `d` inside its cell with quintic weights `f`: the four nested
// mixes of the GLSL summed as the one multilinear weight each corner has.
@inline function cornerTerm(d: Vec4f, f: Vec4f, g: Vec4f, i: int32): float32 {
	const corner: float32 = (d.x - ((i & 1) as float32)) * g.x +
		(d.y - (((i >> 1) & 1) as float32)) * g.y +
		(d.z - (((i >> 2) & 1) as float32)) * g.z +
		(d.w - (((i >> 3) & 1) as float32)) * g.w;
	let weight: float32 = (i & 1) != 0 ? f.x : 1.0 - f.x;
	weight = weight * (((i >> 1) & 1) != 0 ? f.y : 1.0 - f.y);
	weight = weight * (((i >> 2) & 1) != 0 ? f.z : 1.0 - f.z);
	weight = weight * (((i >> 3) & 1) != 0 ? f.w : 1.0 - f.w);
	return corner * weight;
}

// `noise(vec4)` of the point already skewed to `s`: gradient noise on the 16 corners of its 4D cell.
function noiseSkewed(s: Vec4f, drift: NoiseDrift, salt: uint32): float32 {
	const cell: Vec4f = cellOf(s);
	const d: Vec4f = vec4f(s.x - cell.x, s.y - cell.y, s.z - cell.z, s.w - cell.w);
	const f: Vec4f = vec4f(fade(d.x), fade(d.y), fade(d.z), fade(d.w));
	const corners: PrimedCell = primed(cell, drift, salt);
	let sum: float32 = 0.0;
	for (let i: int32 = 0; i < 16; i++) {
		sum = sum + cornerTerm(d, f, cornerGradient(corners, i), i);
	}
	return sum;
}

// The drift of a field moved by (x, y, z, w) input units, skewed and split in float64.
export function noiseDrift(x: float64, y: float64, z: float64, w: float64): NoiseDrift {
	const skew: float64 = (x + y + z) * -0.1666667 + w * -0.5;
	const s: float64[4] = [x + skew, y + skew, z + skew, (x + y + z + w) * 0.5];
	let cell: float32[4] = [0.0, 0.0, 0.0, 0.0];
	let fraction: float32[4] = [0.0, 0.0, 0.0, 0.0];
	for (let k = 0; k < 4; k++) {
		const whole: float64 = Math.floor(s[k]);
		fraction[k] = Math.min(s[k] - whole, 0.99999994) as float32;
		cell[k] = (whole - Math.floor(whole / LATTICE_PERIOD) * LATTICE_PERIOD) as float32;
	}
	return {
		cell: vec4f(cell[0], cell[1], cell[2], cell[3]),
		fraction: vec4f(fraction[0], fraction[1], fraction[2], fraction[3]),
	};
}

export function noise4(p: Vec4f, drift: NoiseDrift): float32 {
	return noiseSkewed(skewed(p, drift), drift, 0);
}

// `noise_3x`: three decorrelated samples, one sheet per salt.
export function noise3(p: Vec4f, drift: NoiseDrift): Vec3f {
	const s: Vec4f = skewed(p, drift);
	let v: Vec3f = vec3f(0.0, 0.0, 0.0);
	for (let i: int32 = 0; i < 3; i++) {
		const n: float32 = noiseSkewed(s, drift, i == 0 ? 0 : (i == 1 ? SHEET_SALT_1 : SHEET_SALT_2));
		if (i == 0) { v.x = n; } else if (i == 1) { v.y = n; } else { v.z = n; }
	}
	return v;
}

// The Noise module's field at `p`: `octaves` is (frequency, count, multiplier, scale), each octave
// `multiplier` times weaker and `scale` times finer than the last, and the sum is their weighted
// mean. `quality` is NoiseQuality's number: Low has one component, Medium two, High three.
export function noiseField(p: Vec3f, octaves: Vec4f, quality: float32, drift: NoiseDrift): Vec3f {
	let sum: Vec3f = vec3f(0.0, 0.0, 0.0);
	let amplitude: float32 = 1.0;
	let frequency: float32 = octaves.x;
	let total: float32 = 0.0;
	const count: int32 = octaves.y as int32;
	for (let o: int32 = 0; o < count; o++) {
		const v: Vec3f = noise3(vec4f(p.x * frequency, p.y * frequency, p.z * frequency, 0.0), drift);
		sum = vec3f(sum.x + v.x * amplitude, sum.y + v.y * amplitude, sum.z + v.z * amplitude);
		total = total + amplitude;
		amplitude = amplitude * octaves.z;
		frequency = frequency * octaves.w;
	}
	if (total > 0.0) {
		const k: float32 = 1.0 / total;
		sum = vec3f(sum.x * k, sum.y * k, sum.z * k);
	}
	if (quality == 0.0) { return vec3f(sum.x, sum.x, sum.x); }
	if (quality == 1.0) { return vec3f(sum.x, sum.y, sum.x); }
	return sum;
}

@inline function sameCell(a: Vec4f, b: Vec4f): boolean {
	return a.x == b.x && a.y == b.y && a.z == b.z && a.w == b.w;
}

// The four samples of one sheet of `curl_3d`: `p` stepped by +e and -e along `a`, then along `b`.
// 0.001 apart, they nearly always share a lattice cell, and then each corner's gradient is computed
// once for all four (3x faster on the CPU than per sample, measured 261 against 770-822 ns per curl
// at -O2); a sample in another cell is taken on its own, with the same result.
function sheetSamples(p: Vec4f, a: Vec4f, b: Vec4f, e: float32, drift: NoiseDrift, salt: uint32): Vec4f {
	const s0: Vec4f = skewed(vec4f(p.x + a.x * e, p.y + a.y * e, p.z + a.z * e, p.w), drift);
	const s1: Vec4f = skewed(vec4f(p.x - a.x * e, p.y - a.y * e, p.z - a.z * e, p.w), drift);
	const s2: Vec4f = skewed(vec4f(p.x + b.x * e, p.y + b.y * e, p.z + b.z * e, p.w), drift);
	const s3: Vec4f = skewed(vec4f(p.x - b.x * e, p.y - b.y * e, p.z - b.z * e, p.w), drift);
	const cell: Vec4f = cellOf(s0);
	if (!sameCell(cellOf(s1), cell) || !sameCell(cellOf(s2), cell) || !sameCell(cellOf(s3), cell)) {
		let v: float32[4] = [0.0, 0.0, 0.0, 0.0];
		for (let k: int32 = 0; k < 4; k++) {
			v[k] = noiseSkewed(k == 0 ? s0 : (k == 1 ? s1 : (k == 2 ? s2 : s3)), drift, salt);
		}
		return vec4f(v[0], v[1], v[2], v[3]);
	}
	// Flat arrays, because the C compiler vectorizes the loops over them.
	let gx: float32[16] = [0.0];
	let gy: float32[16] = [0.0];
	let gz: float32[16] = [0.0];
	let gw: float32[16] = [0.0];
	const corners: PrimedCell = primed(cell, drift, salt);
	for (let i: int32 = 0; i < 16; i++) {
		const g: Vec4f = cornerGradient(corners, i);
		gx[i] = g.x;
		gy[i] = g.y;
		gz[i] = g.z;
		gw[i] = g.w;
	}
	const d0: Vec4f = vec4f(s0.x - cell.x, s0.y - cell.y, s0.z - cell.z, s0.w - cell.w);
	const d1: Vec4f = vec4f(s1.x - cell.x, s1.y - cell.y, s1.z - cell.z, s1.w - cell.w);
	const d2: Vec4f = vec4f(s2.x - cell.x, s2.y - cell.y, s2.z - cell.z, s2.w - cell.w);
	const d3: Vec4f = vec4f(s3.x - cell.x, s3.y - cell.y, s3.z - cell.z, s3.w - cell.w);
	const f0: Vec4f = vec4f(fade(d0.x), fade(d0.y), fade(d0.z), fade(d0.w));
	const f1: Vec4f = vec4f(fade(d1.x), fade(d1.y), fade(d1.z), fade(d1.w));
	const f2: Vec4f = vec4f(fade(d2.x), fade(d2.y), fade(d2.z), fade(d2.w));
	const f3: Vec4f = vec4f(fade(d3.x), fade(d3.y), fade(d3.z), fade(d3.w));
	let v0: float32 = 0.0;
	let v1: float32 = 0.0;
	let v2: float32 = 0.0;
	let v3: float32 = 0.0;
	for (let i: int32 = 0; i < 16; i++) {
		const g: Vec4f = vec4f(gx[i], gy[i], gz[i], gw[i]);
		v0 = v0 + cornerTerm(d0, f0, g, i);
		v1 = v1 + cornerTerm(d1, f1, g, i);
		v2 = v2 + cornerTerm(d2, f2, g, i);
		v3 = v3 + cornerTerm(d3, f3, g, i);
	}
	return vec4f(v0, v1, v2, v3);
}

// `curl_3d`: the normalized curl of `noise_3x` at `p` by central differences of step 0.001 + c,
// sampling of each component only the two slopes the curl reads. Zero where the curl is zero,
// where GLSL's normalize gives NaN.
export function curlNoise(p: Vec4f, c: float32, drift: NoiseDrift): Vec3f {
	const e: float32 = 0.001 + c;
	const alongX: Vec4f = vec4f(1.0, 0.0, 0.0, 0.0);
	const alongY: Vec4f = vec4f(0.0, 1.0, 0.0, 0.0);
	const alongZ: Vec4f = vec4f(0.0, 0.0, 1.0, 0.0);
	let sheets: float32[12] = [0.0];
	// A loop, because a shader compiler inlines each call: three would make its program three times as long.
	for (let i: int32 = 0; i < 3; i++) {
		const v: Vec4f = sheetSamples(
			p, i == 0 ? alongY : alongX, i == 2 ? alongY : alongZ, e, drift, i == 0 ? 0 : (i == 1 ? SHEET_SALT_1 : SHEET_SALT_2),
		);
		sheets[i * 4] = v.x - v.y;
		sheets[i * 4 + 1] = v.z - v.w;
	}
	const x: float32 = sheets[9] - sheets[5];
	const y: float32 = sheets[1] - sheets[8];
	const z: float32 = sheets[4] - sheets[0];
	const length: float32 = sqrt(x * x + y * y + z * z);
	if (!(length > 0.0)) { return vec3f(0.0, 0.0, 0.0); }
	return vec3f(x / length, y / length, z / length);
}

// Godot's TIME * noise_speed (xyz) and TIME * noise_speed_random (w) as the drift of a step, in
// float64 so it keeps its bits however long the system runs.
export function turbulenceDrift(time: float64, speed: Vec3, speedRandom: float32): NoiseDrift {
	return noiseDrift(time * speed.x, time * speed.y, time * speed.z, time * speedRandom);
}

// `get_noise_direction`: the unit direction turbulence pushes a particle at `position` toward.
// `scale` is the shader's value (`shaderNoiseScale` turns the property into it).
export function turbulenceDirection(
	position: Vec3f,
	strength: float32,
	scale: float32,
	drift: NoiseDrift,
): Vec3f {
	let excess: float32 = 0.0;
	if (strength > 1.0) { excess = strength - 1.0; }
	const contrast: float32 = excess * 70.0;
	return curlNoise(vec4f(position.x * scale, position.y * scale, position.z * scale, 0.0), contrast, drift);
}

// How many particles noiseFields and noiseDirections take together: what they keep of them, up to 9 KB,
// stays in the first cache of any CPU.
const LANES: int32 = 32;

// noiseField of `m` particles, the same to the bit: the three sheets read one cell at one place, so its
// corners' weights and offsets serve them all.
export function noiseFields(
	px: float32[BATCH], py: float32[BATCH], pz: float32[BATCH], m: int32, octaves: Vec4f, quality: float32, drift: NoiseDrift,
	ref outX: float32[BATCH], ref outY: float32[BATCH], ref outZ: float32[BATCH],
): void {
	const sheets: int32 = quality == 0.0 ? 1 : (quality == 1.0 ? 2 : 3);
	const count: int32 = octaves.y as int32;
	let total: float32 = 0.0;
	let share: float32 = 1.0;
	for (let o = 0; o < count; o++) {
		total = total + share;
		share = share * octaves.z;
	}
	const mean: float32 = total > 0.0 ? 1.0 / total : 1.0;
	let cellX: float32[LANES] = [0.0]; let cellY: float32[LANES] = [0.0]; let cellZ: float32[LANES] = [0.0]; let cellW: float32[LANES] = [0.0];
	let hx: uint32[LANES * 2] = [0]; let hy: uint32[LANES * 2] = [0]; let hz: uint32[LANES * 2] = [0]; let hw: uint32[LANES * 2] = [0];
	let x: float32[LANES * 2] = [0.0]; let y: float32[LANES * 2] = [0.0]; let z: float32[LANES * 2] = [0.0]; let w: float32[LANES * 2] = [0.0];
	let fx: float32[LANES * 2] = [0.0]; let fy: float32[LANES * 2] = [0.0]; let fz: float32[LANES * 2] = [0.0]; let fw: float32[LANES * 2] = [0.0];
	let corners: uint32[LANES] = [0];
	let hashes: uint32[LANES] = [0];
	let weights: float32[LANES] = [0.0];
	for (let at = 0; at < m; at += LANES) {
		const n: int32 = m - at < LANES ? m - at : LANES;
		const xs = px[at..at + n];
		const ys = py[at..at + n];
		const zs = pz[at..at + n];
		let sums: float32[LANES * 3] = [0.0];
		let amplitude: float32 = 1.0;
		let frequency: float32 = octaves.x;
		for (let o = 0; o < count; o++) {
			let values: float32[LANES * 3] = [0.0];
			for (let k = 0; k < n; k++) {
				const qx: float32 = xs[k] * frequency;
				const qy: float32 = ys[k] * frequency;
				const qz: float32 = zs[k] * frequency;
				const skew: float32 = qx * -0.1666667 + qy * -0.1666667 + qz * -0.1666667 + 0.0 * -0.5;
				const sx: float32 = qx + skew + drift.fraction.x;
				const sy: float32 = qy + skew + drift.fraction.y;
				const sz: float32 = qz + skew + drift.fraction.z;
				const sw: float32 = qx * 0.5 + qy * 0.5 + qz * 0.5 + 0.0 * 0.5 + drift.fraction.w;
				cellX[k] = floor(sx);
				cellY[k] = floor(sy);
				cellZ[k] = floor(sz);
				cellW[k] = floor(sw);
				x[k] = sx - cellX[k];
				y[k] = sy - cellY[k];
				z[k] = sz - cellZ[k];
				w[k] = sw - cellW[k];
			}
			// Apart, because a checked cast keeps a loop from vectorizing.
			for (let k = 0; k < LANES; k++) {
				const lx: uint32 = (bitsOf(cellX[k]) + bitsOf(drift.cell.x)) & LATTICE_MASK;
				hx[k] = lx * PRIME_X;
				hx[LANES + k] = lx == LATTICE_MASK ? 0 : lx * PRIME_X + PRIME_X;
				const ly: uint32 = (bitsOf(cellY[k]) + bitsOf(drift.cell.y)) & LATTICE_MASK;
				hy[k] = ly * PRIME_Y;
				hy[LANES + k] = ly == LATTICE_MASK ? 0 : ly * PRIME_Y + PRIME_Y;
				const lz: uint32 = (bitsOf(cellZ[k]) + bitsOf(drift.cell.z)) & LATTICE_MASK;
				hz[k] = lz * PRIME_Z;
				hz[LANES + k] = lz == LATTICE_MASK ? 0 : lz * PRIME_Z + PRIME_Z;
				const lw: uint32 = (bitsOf(cellW[k]) + bitsOf(drift.cell.w)) & LATTICE_MASK;
				hw[k] = lw * PRIME_W;
				hw[LANES + k] = lw == LATTICE_MASK ? 0 : lw * PRIME_W + PRIME_W;
			}
			for (let k = 0; k < LANES; k++) {
				fx[LANES + k] = fade(x[k]);
				fx[k] = 1.0 - fx[LANES + k];
				x[LANES + k] = x[k] - 1.0;
				fy[LANES + k] = fade(y[k]);
				fy[k] = 1.0 - fy[LANES + k];
				y[LANES + k] = y[k] - 1.0;
				fz[LANES + k] = fade(z[k]);
				fz[k] = 1.0 - fz[LANES + k];
				z[LANES + k] = z[k] - 1.0;
				fw[LANES + k] = fade(w[k]);
				fw[k] = 1.0 - fw[LANES + k];
				w[LANES + k] = w[k] - 1.0;
			}
			for (let i: int32 = 0; i < 16; i++) {
				const sideX: int32 = (i & 1) * LANES;
				const sideY: int32 = ((i >> 1) & 1) * LANES;
				const sideZ: int32 = ((i >> 2) & 1) * LANES;
				const sideW: int32 = ((i >> 3) & 1) * LANES;
				for (let k = 0; k < LANES; k++) {
					corners[k] = hx[sideX + k] ^ hy[sideY + k] ^ hz[sideZ + k] ^ hw[sideW + k];
					weights[k] = fx[sideX + k] * fy[sideY + k] * fz[sideZ + k] * fw[sideW + k];
				}
				for (let sheet = 0; sheet < sheets; sheet++) {
					const salt: uint32 = sheet == 0 ? 0 : (sheet == 1 ? SHEET_SALT_1 : SHEET_SALT_2);
					const to: int32 = sheet * LANES;
					for (let k = 0; k < LANES; k++) { hashes[k] = pcgHash(corners[k] ^ salt); }
					for (let k = 0; k < LANES; k++) {
						const h: uint32 = hashes[k];
						const corner: float32 = x[sideX + k] * (((h & 255) as float32) * BYTE_UNIT - 1.0) +
							y[sideY + k] * ((((h >> 8) & 255) as float32) * BYTE_UNIT - 1.0) +
							z[sideZ + k] * ((((h >> 16) & 255) as float32) * BYTE_UNIT - 1.0) +
							w[sideW + k] * (((h >> 24) as float32) * BYTE_UNIT - 1.0);
						values[to + k] = values[to + k] + corner * weights[k];
					}
				}
			}
			for (let k = 0; k < LANES * 3; k++) { sums[k] = sums[k] + values[k] * amplitude; }
			amplitude = amplitude * octaves.z;
			frequency = frequency * octaves.w;
		}
		// A component the quality leaves out is the first one's.
		const second: int32 = sheets > 1 ? LANES : 0;
		const third: int32 = sheets > 2 ? 2 * LANES : 0;
		let toX = outX[at..at + n];
		let toY = outY[at..at + n];
		let toZ = outZ[at..at + n];
		for (let k = 0; k < n; k++) {
			toX[k] = sums[k] * mean;
			toY[k] = sums[second + k] * mean;
			toZ[k] = sums[third + k] * mean;
		}
	}
}

// noiseDirection of `m` particles, the same to the bit: the corners of the cell a sheet's four samples
// share are walked once for all of them, so the hash and the sums vectorize over the particles. One
// whose samples lie in two cells takes noiseDirection. A pair of halves holds each corner's two sides.
export function noiseDirections(
	px: float32[BATCH], py: float32[BATCH], pz: float32[BATCH], m: int32, strength: float32, scale: float32, drift: NoiseDrift,
	ref outX: float32[BATCH], ref outY: float32[BATCH], ref outZ: float32[BATCH],
): void {
	const excess: float32 = strength > 1.0 ? strength - 1.0 : 0.0;
	const e: float32 = 0.001 + excess * 70.0;
	let split: int32[LANES] = [0];
	let slopeA: float32[LANES * 3] = [0.0]; let slopeB: float32[LANES * 3] = [0.0];
	let hashes: uint32[LANES] = [0];
	let cellX: float32[LANES] = [0.0]; let cellY: float32[LANES] = [0.0]; let cellZ: float32[LANES] = [0.0]; let cellW: float32[LANES] = [0.0];
	let hx: uint32[LANES * 2] = [0]; let hy: uint32[LANES * 2] = [0]; let hz: uint32[LANES * 2] = [0]; let hw: uint32[LANES * 2] = [0];
	let x0: float32[LANES * 2] = [0.0]; let y0: float32[LANES * 2] = [0.0]; let z0: float32[LANES * 2] = [0.0]; let w0: float32[LANES * 2] = [0.0];
	let fx0: float32[LANES * 2] = [0.0]; let fy0: float32[LANES * 2] = [0.0]; let fz0: float32[LANES * 2] = [0.0]; let fw0: float32[LANES * 2] = [0.0];
	let x1: float32[LANES * 2] = [0.0]; let y1: float32[LANES * 2] = [0.0]; let z1: float32[LANES * 2] = [0.0]; let w1: float32[LANES * 2] = [0.0];
	let fx1: float32[LANES * 2] = [0.0]; let fy1: float32[LANES * 2] = [0.0]; let fz1: float32[LANES * 2] = [0.0]; let fw1: float32[LANES * 2] = [0.0];
	let x2: float32[LANES * 2] = [0.0]; let y2: float32[LANES * 2] = [0.0]; let z2: float32[LANES * 2] = [0.0]; let w2: float32[LANES * 2] = [0.0];
	let fx2: float32[LANES * 2] = [0.0]; let fy2: float32[LANES * 2] = [0.0]; let fz2: float32[LANES * 2] = [0.0]; let fw2: float32[LANES * 2] = [0.0];
	let x3: float32[LANES * 2] = [0.0]; let y3: float32[LANES * 2] = [0.0]; let z3: float32[LANES * 2] = [0.0]; let w3: float32[LANES * 2] = [0.0];
	let fx3: float32[LANES * 2] = [0.0]; let fy3: float32[LANES * 2] = [0.0]; let fz3: float32[LANES * 2] = [0.0]; let fw3: float32[LANES * 2] = [0.0];
	let v0: float32[LANES] = [0.0]; let v1: float32[LANES] = [0.0]; let v2: float32[LANES] = [0.0]; let v3: float32[LANES] = [0.0];
	for (let at = 0; at < m; at += LANES) {
		const n: int32 = m - at < LANES ? m - at : LANES;
		const xs = px[at..at + n];
		const ys = py[at..at + n];
		const zs = pz[at..at + n];
		let outs: float32[LANES * 3] = [0.0];
		for (let k = 0; k < n; k++) { split[k] = 0; }
		for (let sheet = 0; sheet < 3; sheet++) {
			const salt: uint32 = sheet == 0 ? 0 : (sheet == 1 ? SHEET_SALT_1 : SHEET_SALT_2);
			// The axes the sheet's samples step along: Y and Z, X and Z, X and Y.
			const ax: float32 = sheet == 0 ? 0.0 : 1.0;
			const ay: float32 = sheet == 0 ? 1.0 : 0.0;
			const by: float32 = sheet == 2 ? 1.0 : 0.0;
			const bz: float32 = sheet == 2 ? 0.0 : 1.0;
			for (let k = 0; k < n; k++) {
				const x: float32 = xs[k] * scale;
				const y: float32 = ys[k] * scale;
				const z: float32 = zs[k] * scale;
				const qx0: float32 = x + ax * e;
				const qy0: float32 = y + ay * e;
				const qz0: float32 = z + 0.0 * e;
				const skew0: float32 = qx0 * -0.1666667 + qy0 * -0.1666667 + qz0 * -0.1666667 + 0.0 * -0.5;
				const sx0: float32 = qx0 + skew0 + drift.fraction.x;
				const sy0: float32 = qy0 + skew0 + drift.fraction.y;
				const sz0: float32 = qz0 + skew0 + drift.fraction.z;
				const sw0: float32 = qx0 * 0.5 + qy0 * 0.5 + qz0 * 0.5 + 0.0 * 0.5 + drift.fraction.w;
				const qx1: float32 = x - ax * e;
				const qy1: float32 = y - ay * e;
				const qz1: float32 = z - 0.0 * e;
				const skew1: float32 = qx1 * -0.1666667 + qy1 * -0.1666667 + qz1 * -0.1666667 + 0.0 * -0.5;
				const sx1: float32 = qx1 + skew1 + drift.fraction.x;
				const sy1: float32 = qy1 + skew1 + drift.fraction.y;
				const sz1: float32 = qz1 + skew1 + drift.fraction.z;
				const sw1: float32 = qx1 * 0.5 + qy1 * 0.5 + qz1 * 0.5 + 0.0 * 0.5 + drift.fraction.w;
				const qx2: float32 = x + 0.0 * e;
				const qy2: float32 = y + by * e;
				const qz2: float32 = z + bz * e;
				const skew2: float32 = qx2 * -0.1666667 + qy2 * -0.1666667 + qz2 * -0.1666667 + 0.0 * -0.5;
				const sx2: float32 = qx2 + skew2 + drift.fraction.x;
				const sy2: float32 = qy2 + skew2 + drift.fraction.y;
				const sz2: float32 = qz2 + skew2 + drift.fraction.z;
				const sw2: float32 = qx2 * 0.5 + qy2 * 0.5 + qz2 * 0.5 + 0.0 * 0.5 + drift.fraction.w;
				const qx3: float32 = x - 0.0 * e;
				const qy3: float32 = y - by * e;
				const qz3: float32 = z - bz * e;
				const skew3: float32 = qx3 * -0.1666667 + qy3 * -0.1666667 + qz3 * -0.1666667 + 0.0 * -0.5;
				const sx3: float32 = qx3 + skew3 + drift.fraction.x;
				const sy3: float32 = qy3 + skew3 + drift.fraction.y;
				const sz3: float32 = qz3 + skew3 + drift.fraction.z;
				const sw3: float32 = qx3 * 0.5 + qy3 * 0.5 + qz3 * 0.5 + 0.0 * 0.5 + drift.fraction.w;
				const cx: float32 = floor(sx0);
				const cy: float32 = floor(sy0);
				const cz: float32 = floor(sz0);
				const cw: float32 = floor(sw0);
				let apart: int32 = split[k];
				apart = apart | (floor(sx1) != cx ? 1 : 0) | (floor(sy1) != cy ? 1 : 0) | (floor(sz1) != cz ? 1 : 0) | (floor(sw1) != cw ? 1 : 0);
				apart = apart | (floor(sx2) != cx ? 1 : 0) | (floor(sy2) != cy ? 1 : 0) | (floor(sz2) != cz ? 1 : 0) | (floor(sw2) != cw ? 1 : 0);
				apart = apart | (floor(sx3) != cx ? 1 : 0) | (floor(sy3) != cy ? 1 : 0) | (floor(sz3) != cz ? 1 : 0) | (floor(sw3) != cw ? 1 : 0);
				split[k] = apart;
				x0[k] = sx0 - cx;
				y0[k] = sy0 - cy;
				z0[k] = sz0 - cz;
				w0[k] = sw0 - cw;
				x1[k] = sx1 - cx;
				y1[k] = sy1 - cy;
				z1[k] = sz1 - cz;
				w1[k] = sw1 - cw;
				x2[k] = sx2 - cx;
				y2[k] = sy2 - cy;
				z2[k] = sz2 - cz;
				w2[k] = sw2 - cw;
				x3[k] = sx3 - cx;
				y3[k] = sy3 - cy;
				z3[k] = sz3 - cz;
				w3[k] = sw3 - cw;
				cellX[k] = cx;
				cellY[k] = cy;
				cellZ[k] = cz;
				cellW[k] = cw;
			}
			// Apart, because a checked cast keeps a loop from vectorizing.
			for (let k = 0; k < n; k++) {
				const lx: uint32 = (bitsOf(cellX[k]) + bitsOf(drift.cell.x)) & LATTICE_MASK;
				hx[k] = lx * PRIME_X ^ salt;
				hx[LANES + k] = (lx == LATTICE_MASK ? 0 : lx * PRIME_X + PRIME_X) ^ salt;
				const ly: uint32 = (bitsOf(cellY[k]) + bitsOf(drift.cell.y)) & LATTICE_MASK;
				hy[k] = ly * PRIME_Y;
				hy[LANES + k] = (ly == LATTICE_MASK ? 0 : ly * PRIME_Y + PRIME_Y);
				const lz: uint32 = (bitsOf(cellZ[k]) + bitsOf(drift.cell.z)) & LATTICE_MASK;
				hz[k] = lz * PRIME_Z;
				hz[LANES + k] = (lz == LATTICE_MASK ? 0 : lz * PRIME_Z + PRIME_Z);
				const lw: uint32 = (bitsOf(cellW[k]) + bitsOf(drift.cell.w)) & LATTICE_MASK;
				hw[k] = lw * PRIME_W;
				hw[LANES + k] = (lw == LATTICE_MASK ? 0 : lw * PRIME_W + PRIME_W);
			}
			for (let k = 0; k < n; k++) {
				fx0[LANES + k] = fade(x0[k]);
				fx0[k] = 1.0 - fx0[LANES + k];
				x0[LANES + k] = x0[k] - 1.0;
				fy0[LANES + k] = fade(y0[k]);
				fy0[k] = 1.0 - fy0[LANES + k];
				y0[LANES + k] = y0[k] - 1.0;
				fz0[LANES + k] = fade(z0[k]);
				fz0[k] = 1.0 - fz0[LANES + k];
				z0[LANES + k] = z0[k] - 1.0;
				fw0[LANES + k] = fade(w0[k]);
				fw0[k] = 1.0 - fw0[LANES + k];
				w0[LANES + k] = w0[k] - 1.0;
				v0[k] = 0.0;
			}
			for (let k = 0; k < n; k++) {
				fx1[LANES + k] = fade(x1[k]);
				fx1[k] = 1.0 - fx1[LANES + k];
				x1[LANES + k] = x1[k] - 1.0;
				fy1[LANES + k] = fade(y1[k]);
				fy1[k] = 1.0 - fy1[LANES + k];
				y1[LANES + k] = y1[k] - 1.0;
				fz1[LANES + k] = fade(z1[k]);
				fz1[k] = 1.0 - fz1[LANES + k];
				z1[LANES + k] = z1[k] - 1.0;
				fw1[LANES + k] = fade(w1[k]);
				fw1[k] = 1.0 - fw1[LANES + k];
				w1[LANES + k] = w1[k] - 1.0;
				v1[k] = 0.0;
			}
			for (let k = 0; k < n; k++) {
				fx2[LANES + k] = fade(x2[k]);
				fx2[k] = 1.0 - fx2[LANES + k];
				x2[LANES + k] = x2[k] - 1.0;
				fy2[LANES + k] = fade(y2[k]);
				fy2[k] = 1.0 - fy2[LANES + k];
				y2[LANES + k] = y2[k] - 1.0;
				fz2[LANES + k] = fade(z2[k]);
				fz2[k] = 1.0 - fz2[LANES + k];
				z2[LANES + k] = z2[k] - 1.0;
				fw2[LANES + k] = fade(w2[k]);
				fw2[k] = 1.0 - fw2[LANES + k];
				w2[LANES + k] = w2[k] - 1.0;
				v2[k] = 0.0;
			}
			for (let k = 0; k < n; k++) {
				fx3[LANES + k] = fade(x3[k]);
				fx3[k] = 1.0 - fx3[LANES + k];
				x3[LANES + k] = x3[k] - 1.0;
				fy3[LANES + k] = fade(y3[k]);
				fy3[k] = 1.0 - fy3[LANES + k];
				y3[LANES + k] = y3[k] - 1.0;
				fz3[LANES + k] = fade(z3[k]);
				fz3[k] = 1.0 - fz3[LANES + k];
				z3[LANES + k] = z3[k] - 1.0;
				fw3[LANES + k] = fade(w3[k]);
				fw3[k] = 1.0 - fw3[LANES + k];
				w3[LANES + k] = w3[k] - 1.0;
				v3[k] = 0.0;
			}
			for (let i: int32 = 0; i < 16; i++) {
				const sideX: int32 = (i & 1) * LANES;
				const sideY: int32 = ((i >> 1) & 1) * LANES;
				const sideZ: int32 = ((i >> 2) & 1) * LANES;
				const sideW: int32 = ((i >> 3) & 1) * LANES;
				for (let k = 0; k < n; k++) { hashes[k] = pcgHash(hx[sideX + k] ^ hy[sideY + k] ^ hz[sideZ + k] ^ hw[sideW + k]); }
				for (let k = 0; k < n; k++) {
					const h: uint32 = hashes[k];
					const gx: float32 = ((h & 255) as float32) * BYTE_UNIT - 1.0;
					const gy: float32 = (((h >> 8) & 255) as float32) * BYTE_UNIT - 1.0;
					const gz: float32 = (((h >> 16) & 255) as float32) * BYTE_UNIT - 1.0;
					const gw: float32 = ((h >> 24) as float32) * BYTE_UNIT - 1.0;
					const corner0: float32 = x0[sideX + k] * gx + y0[sideY + k] * gy + z0[sideZ + k] * gz + w0[sideW + k] * gw;
					v0[k] = v0[k] + corner0 * (fx0[sideX + k] * fy0[sideY + k] * fz0[sideZ + k] * fw0[sideW + k]);
					const corner1: float32 = x1[sideX + k] * gx + y1[sideY + k] * gy + z1[sideZ + k] * gz + w1[sideW + k] * gw;
					v1[k] = v1[k] + corner1 * (fx1[sideX + k] * fy1[sideY + k] * fz1[sideZ + k] * fw1[sideW + k]);
					const corner2: float32 = x2[sideX + k] * gx + y2[sideY + k] * gy + z2[sideZ + k] * gz + w2[sideW + k] * gw;
					v2[k] = v2[k] + corner2 * (fx2[sideX + k] * fy2[sideY + k] * fz2[sideZ + k] * fw2[sideW + k]);
					const corner3: float32 = x3[sideX + k] * gx + y3[sideY + k] * gy + z3[sideZ + k] * gz + w3[sideW + k] * gw;
					v3[k] = v3[k] + corner3 * (fx3[sideX + k] * fy3[sideY + k] * fz3[sideZ + k] * fw3[sideW + k]);
				}
			}
			for (let k = 0; k < n; k++) {
				slopeA[sheet * LANES + k] = v0[k] - v1[k];
				slopeB[sheet * LANES + k] = v2[k] - v3[k];
			}
		}
		for (let k = 0; k < n; k++) {
			const x: float32 = slopeB[2 * LANES + k] - slopeB[LANES + k];
			const y: float32 = slopeB[k] - slopeA[2 * LANES + k];
			const z: float32 = slopeA[LANES + k] - slopeA[k];
			const length: float32 = sqrt(x * x + y * y + z * z);
			outs[k] = length > 0.0 ? x / length : 0.0;
			outs[LANES + k] = length > 0.0 ? y / length : 0.0;
			outs[2 * LANES + k] = length > 0.0 ? z / length : 0.0;
		}
		let toX = outX[at..at + n];
		let toY = outY[at..at + n];
		let toZ = outZ[at..at + n];
		for (let k = 0; k < n; k++) {
			toX[k] = outs[k];
			toY[k] = outs[LANES + k];
			toZ[k] = outs[2 * LANES + k];
		}
		for (let k = 0; k < n; k++) {
			if (split[k] == 0) { continue; }
			const d: Vec3 = noiseDirection(vec3(xs[k], ys[k], zs[k]), strength, scale, drift);
			toX[k] = d.x;
			toY[k] = d.y;
			toZ[k] = d.z;
		}
	}
}

export function noiseDirection(position: Vec3, strength: float32, scale: float32, drift: NoiseDrift): Vec3 {
	const d: Vec3f = turbulenceDirection(vec3f(position.x, position.y, position.z), strength, scale, drift);
	return vec3(d.x, d.y, d.z);
}

// set_turbulence_noise_scale (cpp:1812-1819): the property the author sets, 0 to 10, becomes the
// frequency the shader multiplies positions by.
export function shaderNoiseScale(property: float32): float32 {
	const base: float32 = 4.0;
	const rescale: float32 = base / (Math.pow(10.0, 0.25) as float32);
	return (Math.pow(property as float64, 0.25) as float32) * rescale - base;
}
