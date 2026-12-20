// Godot 4.5's particle turbulence field, transcribed from the GLSL ParticleProcessMaterial writes
// (scene/resources/particle_process_material.cpp at 4.5-stable: `grad` 405-412, `noise` 414-445,
// `noise_3x` 449-455, `curl_3d` 457-472, `get_noise_direction` 474-481). Godot is Y up and right
// handed as this port is, so its axes are used as they stand.
// `get_noise_direction`'s last line (cpp:479, `mix(0.9 * n, n, strength - 9.0)`) only scales the
// direction by 0.1 * strength, and both uses normalize it again (cpp:1050, 1052), so it is dropped.
// Written in the shader vocabulary, so the CPU simulation and a GPU kernel run the same functions.

import { Vec3, vec3 } from "../math/math3d";
import { Vec3f, Vec4f, floor, fract, sqrt, vec3f, vec4f } from "../shader/std";

const HASH_SCALE: float32 = 2365.952041;
// 1.7320508 * 2048.333333, the w step between the three sheets of `noise_3x`.
const SHEET_OFFSET: float32 = 3547.8173880893164;

@inline function gradX(px: float32, py: float32, pz: float32, pw: float32): float32 {
	return fract(px * 0.143081 + py * 0.001724 + pz * 0.280166 + pw * 0.262771);
}

@inline function gradY(px: float32, py: float32, pz: float32, pw: float32): float32 {
	return fract(px * 0.645401 + py * -0.047791 + pz * -0.146698 + pw * 0.595016);
}

@inline function gradZ(px: float32, py: float32, pz: float32, pw: float32): float32 {
	return fract(px * -0.499665 + py * -0.095734 + pz * 0.425674 + pw * -0.207367);
}

@inline function gradW(px: float32, py: float32, pz: float32, pw: float32): float32 {
	return fract(px * -0.013596 + py * -0.848588 + pz * 0.423736 + pw * 0.17044);
}

@inline function fade(d: float32): float32 {
	const inner: float32 = d * 6.0 - 15.0;
	const middle: float32 = d * inner + 10.0;
	return d * d * d * middle;
}

// `grad` of the lattice corner `i` (offset (i & 1, i >> 1 & 1, i >> 2 & 1, i >> 3 & 1)) of `cell`.
@inline function cornerGradient(cell: Vec4f, i: int32): Vec4f {
	const x: float32 = cell.x + ((i & 1) as float32);
	const y: float32 = cell.y + (((i >> 1) & 1) as float32);
	const z: float32 = cell.z + (((i >> 2) & 1) as float32);
	const w: float32 = cell.w + (((i >> 3) & 1) as float32);
	const qx: float32 = gradX(x, y, z, w);
	const qy: float32 = gradY(x, y, z, w);
	const qz: float32 = gradZ(x, y, z, w);
	const qw: float32 = gradW(x, y, z, w);
	return vec4f(
		fract(qx * qy * HASH_SCALE) * 2.0 - 1.0,
		fract(qy * qz * HASH_SCALE) * 2.0 - 1.0,
		fract(qz * qw * HASH_SCALE) * 2.0 - 1.0,
		fract(qw * qx * HASH_SCALE) * 2.0 - 1.0,
	);
}

// The skewed point of `noise(vec4)`; its floor is the lattice cell the sample reads.
@inline function skewed(c: Vec4f): Vec4f {
	const skew: float32 = c.x * -0.1666667 + c.y * -0.1666667 + c.z * -0.1666667 + c.w * -0.5;
	return vec4f(c.x + skew, c.y + skew, c.z + skew, c.x * 0.5 + c.y * 0.5 + c.z * 0.5 + c.w * 0.5);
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
function noiseSkewed(s: Vec4f): float32 {
	const cell: Vec4f = cellOf(s);
	const d: Vec4f = vec4f(s.x - cell.x, s.y - cell.y, s.z - cell.z, s.w - cell.w);
	const f: Vec4f = vec4f(fade(d.x), fade(d.y), fade(d.z), fade(d.w));
	let sum: float32 = 0.0;
	for (let i: int32 = 0; i < 16; i++) {
		sum = sum + cornerTerm(d, f, cornerGradient(cell, i), i);
	}
	return sum;
}

export function noise4(cx: float32, cy: float32, cz: float32, cw: float32): float32 {
	return noiseSkewed(skewed(vec4f(cx, cy, cz, cw)));
}

// `noise_3x`: three decorrelated samples, the second and third a fixed step along w.
export function noise3(px: float32, py: float32, pz: float32, pw: float32): Vec3 {
	return vec3(
		noise4(px, py, pz, pw),
		noise4(px, py, pz, pw + SHEET_OFFSET),
		noise4(px, py, pz, pw - SHEET_OFFSET),
	);
}

@inline function sameCell(a: Vec4f, b: Vec4f): boolean {
	return a.x == b.x && a.y == b.y && a.z == b.z && a.w == b.w;
}

// The four samples of one sheet of `curl_3d`: `p` stepped by +e and -e along `a`, then along `b`.
// 0.001 apart, they nearly always share a lattice cell, and then each corner's gradient is computed
// once for all four (3x faster on the CPU than per sample, measured 261 against 770-822 ns per curl
// at -O2); a sample in another cell is taken on its own, with the same result.
function sheetSamples(p: Vec4f, a: Vec4f, b: Vec4f, e: float32): Vec4f {
	const s0: Vec4f = skewed(vec4f(p.x + a.x * e, p.y + a.y * e, p.z + a.z * e, p.w));
	const s1: Vec4f = skewed(vec4f(p.x - a.x * e, p.y - a.y * e, p.z - a.z * e, p.w));
	const s2: Vec4f = skewed(vec4f(p.x + b.x * e, p.y + b.y * e, p.z + b.z * e, p.w));
	const s3: Vec4f = skewed(vec4f(p.x - b.x * e, p.y - b.y * e, p.z - b.z * e, p.w));
	const cell: Vec4f = cellOf(s0);
	if (!sameCell(cellOf(s1), cell) || !sameCell(cellOf(s2), cell) || !sameCell(cellOf(s3), cell)) {
		return vec4f(noiseSkewed(s0), noiseSkewed(s1), noiseSkewed(s2), noiseSkewed(s3));
	}
	// Flat arrays, because the C compiler vectorizes the loops over them.
	let gx: float32[16] = [0.0];
	let gy: float32[16] = [0.0];
	let gz: float32[16] = [0.0];
	let gw: float32[16] = [0.0];
	for (let i: int32 = 0; i < 16; i++) {
		const g: Vec4f = cornerGradient(cell, i);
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
export function curlNoise(p: Vec4f, c: float32): Vec3f {
	const e: float32 = 0.001 + c;
	const alongX: Vec4f = vec4f(1.0, 0.0, 0.0, 0.0);
	const alongY: Vec4f = vec4f(0.0, 1.0, 0.0, 0.0);
	const alongZ: Vec4f = vec4f(0.0, 0.0, 1.0, 0.0);
	const first: Vec4f = sheetSamples(p, alongY, alongZ, e);
	const second: Vec4f = sheetSamples(vec4f(p.x, p.y, p.z, p.w + SHEET_OFFSET), alongX, alongZ, e);
	const third: Vec4f = sheetSamples(vec4f(p.x, p.y, p.z, p.w - SHEET_OFFSET), alongX, alongY, e);
	const x: float32 = (third.z - third.w) - (second.z - second.w);
	const y: float32 = (first.z - first.w) - (third.x - third.y);
	const z: float32 = (second.x - second.y) - (first.x - first.y);
	const length: float32 = sqrt(x * x + y * y + z * z);
	if (!(length > 0.0)) { return vec3f(0.0, 0.0, 0.0); }
	return vec3f(x / length, y / length, z / length);
}

// `get_noise_direction`: the unit direction turbulence pushes a particle at `position` toward.
// `scale` is the shader's value (`shaderNoiseScale` turns the property into it), `speed` and
// `speedRandom` the drift of the field along x, y, z and w per second of `time`.
export function turbulenceDirection(
	position: Vec3f,
	time: float32,
	strength: float32,
	scale: float32,
	speed: Vec3f,
	speedRandom: float32,
): Vec3f {
	let excess: float32 = 0.0;
	if (strength > 1.0) { excess = strength - 1.0; }
	const contrast: float32 = excess * 70.0;
	return curlNoise(vec4f(
		position.x * scale + time * speed.x,
		position.y * scale + time * speed.y,
		position.z * scale + time * speed.z,
		time * speedRandom,
	), contrast);
}

export function noiseDirection(
	position: Vec3,
	time: float32,
	strength: float32,
	scale: float32,
	speed: Vec3,
	speedRandom: float32,
): Vec3 {
	const d: Vec3f = turbulenceDirection(
		vec3f(position.x, position.y, position.z), time, strength, scale, vec3f(speed.x, speed.y, speed.z), speedRandom,
	);
	return vec3(d.x, d.y, d.z);
}

// set_turbulence_noise_scale (cpp:1812-1819): the property the author sets, 0 to 10, becomes the
// frequency the shader multiplies positions by.
export function shaderNoiseScale(property: float32): float32 {
	const base: float32 = 4.0;
	const rescale: float32 = base / (Math.pow(10.0, 0.25) as float32);
	return (Math.pow(property as float64, 0.25) as float32) * rescale - base;
}
