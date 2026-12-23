// meshoptimizer 67a14bf, src/vertexfilter.cpp (../meshopt.ms).
// Copyright (c) 2016-2026 Arseny Kapoulkine, MIT licence: meshoptimizer-LICENSE.md.

import { putUint32, uint32At } from "./bytes";

function signedAt(bytes: Readonly<Span<uint8>>, at: int32, size: int32): int32 {
	if (size == 1) {
		const v = bytes[at] as int32;
		return v >= 128 ? v - 256 : v;
	}
	const v: int32 = (bytes[at] as int32) | ((bytes[at + 1] as int32) << 8);
	return v >= 32768 ? v - 65536 : v;
}

function putComponent(bytes: Span<uint8>, at: int32, size: int32, value: int32): void {
	bytes[at] = (value & 255) as uint8;
	if (size == 2) { bytes[at + 1] = ((value >> 8) & 255) as uint8; }
}

// The C's int(v + 0.5) away from zero. A value a hostile file drove out of range or to NaN
// becomes 0, because the filters' own checks do not cover it.
function rounded(v: float32): int32 {
	if (!(v > -65537.0 && v < 65537.0)) { return 0; }
	return (v + (v >= 0.0 ? 0.5 : -0.5)) as int32;
}

export function filterOctahedral(data: Span<uint8>, count: int32, stride: int32): void {
	const size: int32 = stride / 4;
	const max: float32 = size == 1 ? 127.0 : 32767.0;
	for (let i: int32 = 0; i < count; i++) {
		const at: int32 = i * stride;
		let x = signedAt(data, at, size) as float32;
		let y = signedAt(data, at + size, size) as float32;
		const one = signedAt(data, at + size * 2, size) as float32;
		const z: float32 = one - (x >= 0.0 ? x : -x) - (y >= 0.0 ? y : -y);
		const t: float32 = z >= 0.0 ? 0.0 : z;
		x += x >= 0.0 ? t : -t;
		y += y >= 0.0 ? t : -t;
		const s: float32 = max / (Math.sqrt(x * x + y * y + z * z) as float32);
		putComponent(data, at, size, rounded(x * s));
		putComponent(data, at + size, size, rounded(y * s));
		putComponent(data, at + size * 2, size, rounded(z * s));
	}
}

export function filterQuaternion(data: Span<uint8>, count: int32): void {
	const scale: float32 = 23169.767;
	for (let i: int32 = 0; i < count; i++) {
		const at: int32 = i * 8;
		const packed: int32 = signedAt(data, at + 6, 2);
		const s = (packed | 3) as float32;
		const x = signedAt(data, at, 2) as float32;
		const y = signedAt(data, at + 2, 2) as float32;
		const z = signedAt(data, at + 4, 2) as float32;
		const ww: float32 = s * s * 2.0 - x * x - y * y - z * z;
		const w: float32 = Math.sqrt(ww >= 0.0 ? ww : 0.0) as float32;
		const ss: float32 = scale / s;
		const largest: int32 = packed & 3;
		putComponent(data, at + ((largest + 1) & 3) * 2, 2, rounded(x * ss));
		putComponent(data, at + ((largest + 2) & 3) * 2, 2, rounded(y * ss));
		putComponent(data, at + ((largest + 3) & 3) * 2, 2, rounded(z * ss));
		putComponent(data, at + largest * 2, 2, rounded(w * ss));
	}
}

// ldexp(mantissa, exponent) as float32 bits: exact, since the mantissa has 24 bits. An exponent
// outside the format's -100..100 that leaves the normal range becomes 0 or infinity.
function exponentialBits(v: uint32): uint32 {
	const negative: boolean = (v & 0x800000) != 0;
	let mantissa: uint32 = v & 0xffffff;
	if (negative) { mantissa = 0x1000000 - mantissa; }
	if (mantissa == 0) { return 0; }
	let exponent: int32 = (v >> 24) as int32;
	if (exponent >= 128) { exponent -= 256; }
	exponent += 150;
	while (mantissa < 0x800000) {
		mantissa = mantissa << 1;
		exponent--;
	}
	const sign: uint32 = negative ? 0x80000000 : 0;
	if (mantissa >= 0x1000000) { mantissa = mantissa >> 1; exponent++; }
	if (exponent <= 0) { return sign; }
	if (exponent >= 255) { return sign | 0x7f800000; }
	return sign | ((exponent as uint32) << 23) | (mantissa & 0x7fffff);
}

export function filterExponential(data: Span<uint8>, count: int32, stride: int32): void {
	for (let at: int32 = 0; at < count * stride; at += 4) {
		putUint32(data, at, exponentialBits(uint32At(data, at)));
	}
}

export function filterColor(data: Span<uint8>, count: int32, stride: int32): void {
	const size: int32 = stride / 4;
	const mask: int32 = size == 1 ? 255 : 65535;
	for (let i: int32 = 0; i < count; i++) {
		const at: int32 = i * stride;
		const packed: int32 = signedAt(data, at + size * 3, size) & mask;
		let full: int32 = packed | (packed >> 1);
		full |= full >> 2;
		full |= full >> 4;
		full |= full >> 8;
		const y: int32 = signedAt(data, at, size) & mask;
		const co: int32 = signedAt(data, at + size, size);
		const cg: int32 = signedAt(data, at + size * 2, size);
		const alpha: int32 = ((packed << 1) & full) | (packed & 1);
		const s: float32 = (mask as float32) / (full as float32);
		putComponent(data, at, size, rounded(((y + co - cg) as float32) * s));
		putComponent(data, at + size, size, rounded(((y + cg) as float32) * s));
		putComponent(data, at + size * 2, size, rounded(((y - co - cg) as float32) * s));
		putComponent(data, at + size * 3, size, rounded((alpha as float32) * s));
	}
}
