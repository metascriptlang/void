import { Component, JpegDecoder } from "./decoder";

enum Resampler {
	One,
	V2,
	H2,
	Hv2,
	Generic,
}

export class Plane {
	buf: uint8[] = [];
	off: int32 = 0;
}

@inline
export function sample(this p: Plane, i: int32): int32 {
	return p.buf[p.off + i] as int32;
}

export class Resample {
	kind: Resampler = Resampler.One;
	line0: int32 = 0;
	line1: int32 = 0;
	hs: int32 = 0;
	vs: int32 = 0;
	wLores: int32 = 0;
	ystep: int32 = 0;
	ypos: int32 = 0;
}

function div4(x: int32): uint8 {
	return (x >> 2) as uint8;
}

function div16(x: int32): uint8 {
	return (x >> 4) as uint8;
}

function resampleV2(out: uint8[], near: uint8[], nearOff: int32, far: uint8[], farOff: int32, w: int32): void {
	for (let i: int32 = 0; i < w; i++) {
		out[i] = div4(3 * (near[nearOff + i] as int32) + (far[farOff + i] as int32) + 2);
	}
}

function resampleH2(out: uint8[], input: uint8[], inOff: int32, w: int32): void {
	if (w == 1) {
		out[0] = input[inOff];
		out[1] = input[inOff];
		return;
	}
	out[0] = input[inOff];
	out[1] = div4((input[inOff] as int32) * 3 + (input[inOff + 1] as int32) + 2);
	let i: int32 = 0;
	for (i = 1; i < w - 1; i++) {
		const n = 3 * (input[inOff + i] as int32) + 2;
		out[i * 2] = div4(n + (input[inOff + i - 1] as int32));
		out[i * 2 + 1] = div4(n + (input[inOff + i + 1] as int32));
	}
	out[i * 2] = div4((input[inOff + w - 2] as int32) * 3 + (input[inOff + w - 1] as int32) + 2);
	out[i * 2 + 1] = input[inOff + w - 1];
}

function resampleHv2(out: uint8[], near: uint8[], nearOff: int32, far: uint8[], farOff: int32, w: int32): void {
	if (w == 1) {
		const value = div4(3 * (near[nearOff] as int32) + (far[farOff] as int32) + 2);
		out[0] = value;
		out[1] = value;
		return;
	}
	let t0: int32;
	let t1 = 3 * (near[nearOff] as int32) + (far[farOff] as int32);
	out[0] = div4(t1 + 2);
	for (let i: int32 = 1; i < w; i++) {
		t0 = t1;
		t1 = 3 * (near[nearOff + i] as int32) + (far[farOff + i] as int32);
		out[i * 2 - 1] = div16(3 * t0 + t1 + 8);
		out[i * 2] = div16(3 * t1 + t0 + 8);
	}
	out[w * 2 - 1] = div4(t1 + 2);
}

// Nearest neighbour.
function resampleGeneric(out: uint8[], input: uint8[], inOff: int32, w: int32, hs: int32): void {
	for (let i: int32 = 0; i < w; i++) {
		for (let n: int32 = 0; n < hs; n++) { out[i * hs + n] = input[inOff + i]; }
	}
}

function pickResampler(hs: int32, vs: int32): Resampler {
	if (hs == 1 && vs == 1) { return Resampler.One; }
	if (hs == 1 && vs == 2) { return Resampler.V2; }
	if (hs == 2 && vs == 1) { return Resampler.H2; }
	if (hs == 2 && vs == 2) { return Resampler.Hv2; }
	return Resampler.Generic;
}

// One row of component k, resampled to the image's width; plane says where it is.
export function resampleRow(this j: JpegDecoder, k: int32, r: Resample, plane: Plane): void {
	const comp = j.comps[k];
	const yBot = r.ystep >= (r.vs >> 1);
	const nearOff = yBot ? r.line1 : r.line0;
	const farOff = yBot ? r.line0 : r.line1;
	plane.buf = comp.linebuf;
	plane.off = 0;
	match (r.kind) {
		Resampler.One => {
			plane.buf = comp.data;
			plane.off = nearOff;
		},
		Resampler.V2 => resampleV2(comp.linebuf, comp.data, nearOff, comp.data, farOff, r.wLores),
		Resampler.H2 => resampleH2(comp.linebuf, comp.data, nearOff, r.wLores),
		Resampler.Hv2 => resampleHv2(comp.linebuf, comp.data, nearOff, comp.data, farOff, r.wLores),
		Resampler.Generic => resampleGeneric(comp.linebuf, comp.data, nearOff, r.wLores, r.hs),
	}
	r.ystep++;
	if (r.ystep >= r.vs) {
		r.ystep = 0;
		r.line0 = r.line1;
		r.ypos++;
		if (r.ypos < comp.y) { r.line1 += comp.w2; }
	}
}

export function resamplerOf(this j: JpegDecoder, comp: Component): Resample {
	const r = new Resample();
	r.hs = j.imgHMax / comp.h;
	r.vs = j.imgVMax / comp.v;
	r.ystep = r.vs >> 1;
	r.wLores = (j.imgX + r.hs - 1) / r.hs;
	r.kind = pickResampler(r.hs, r.vs);
	return r;
}
