import { Texture } from "../gpu/texture";
import { bitcastF32toU32 } from "../shader/std";
import { ImageViewId, NO_IMAGE } from "../gpu/handles";

let fakeTextures: Vec<Texture> = [];

export function fakeTexture(view: uint32): Texture {
	for (let i = 0; i < fakeTextures.length; i++) {
		if (fakeTextures[i].view != view) { continue; }
		if (fakeTextures[i].isLost()) {
			fakeTextures[i] = Texture.adopt(NO_IMAGE, view as ImageViewId, 1, 1);
		}
		return fakeTextures[i];
	}
	const texture: Texture = Texture.adopt(NO_IMAGE, view as ImageViewId, 1, 1);
	fakeTextures.push(texture);
	return texture;
}

export function approx(a: float32, b: float32): boolean {
	let d: float32 = a - b;
	if (d < 0.0) { d = -d; }
	return d < 0.005;
}

export function sameElements<T>(a: Readonly<Span<T>>, b: Readonly<Span<T>>): boolean {
	if (a.length != b.length) { return false; }
	for (let i = 0; i < a.length; i++) {
		if (a[i] != b[i]) { return false; }
	}
	return true;
}

export function sameLanes(
	made: Readonly<Span<float32>>,
	expected: Readonly<Span<float32>>,
): boolean {
	if (made.length != expected.length) { return false; }
	for (let i = 0; i < expected.length; i++) {
		if (bitcastF32toU32(made[i]) != bitcastF32toU32(expected[i])) { return false; }
	}
	return true;
}

export function approxRel(a: float32, b: float32, tolPct: float32): boolean {
	let d: float32 = a - b;
	if (d < 0.0) { d = -d; }
	let m: float32 = b;
	if (m < 0.0) { m = -m; }
	return d <= m * tolPct * 0.01;
}

export function meshTriArea(mesh: float32[]): float32 {
	let total: float32 = 0.0;
	const len: int32 = mesh.length as int32;
	let i: int32 = 0;
	while (i + 24 <= len) {
		const ax: float32 = mesh[i];
		const ay: float32 = mesh[i + 1];
		const bx: float32 = mesh[i + 8];
		const by: float32 = mesh[i + 9];
		const cx: float32 = mesh[i + 16];
		const cy: float32 = mesh[i + 17];
		let cr: float32 = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
		if (cr < 0.0) { cr = -cr; }
		total = total + cr * 0.5;
		i = i + 24;
	}
	return total;
}

export function meshHasVert(mesh: float32[], x: float32, y: float32): boolean {
	const len: int32 = mesh.length as int32;
	let i: int32 = 0;
	while (i + 8 <= len) {
		if (approx(mesh[i], x) && approx(mesh[i + 1], y)) { return true; }
		i = i + 8;
	}
	return false;
}

export function meshHasVertUV(
	mesh: float32[],
	x: float32,
	y: float32,
	u: float32,
	v: float32,
): boolean {
	const len: int32 = mesh.length as int32;
	let i: int32 = 0;
	while (i + 8 <= len) {
		if (approx(mesh[i], x) && approx(mesh[i + 1], y) && approx(mesh[i + 2], u) &&
				approx(mesh[i + 3], v)) {
			return true;
		}
		i = i + 8;
	}
	return false;
}

// A shape's vertices as its triangles draw them, `width` floats each.
export function drawnColumn(
	column: Readonly<Span<float32>>, indices: Readonly<Span<int32>>, width: int32,
): float32[] {
	const out: float32[] = [];
	for (const at of indices) {
		for (let k: int32 = 0; k < width; k++) { out.push(column[at * width + k]); }
	}
	return out;
}
