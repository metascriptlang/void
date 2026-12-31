// The part of a triangle inside the view, in clip space, before its corners are divided by w
// (D3D11.3 functional specification, 15.4). Sutherland and Hodgman's walk, one plane at a time.

// A vertex is x, y, z, w and then its varyings.
export const HEAD = 4;
// No vertex goes further from the middle of the view than this many times its half, so its place on
// the screen stays a number the edges can count.
const GUARD: float32 = 16.0;
const LEAST_W: float32 = 1.0e-6;
const PLANES = 7;

let kept: float32[] = [];
let next: float32[] = [];

// How far a vertex is inside plane p; below 0 it is outside.
function inside(vertices: Readonly<Span<float32>>, at: int32, plane: int32): float32 {
	const w = vertices[at + 3];
	return match (plane) {
		0 => w - LEAST_W,
		1 => GUARD * w - vertices[at],
		2 => GUARD * w + vertices[at],
		3 => GUARD * w - vertices[at + 1],
		4 => GUARD * w + vertices[at + 1],
		5 => vertices[at + 2],
		_ => w - vertices[at + 2],
	};
}

function planesOf(depthClips: boolean): int32 {
	return depthClips ? PLANES : PLANES - 2;
}

export function isInside(
	vertices: Readonly<Span<float32>>,
	at: int32,
	depthClips: boolean,
): boolean {
	for (let plane = 0; plane < planesOf(depthClips); plane++) {
		if (!(inside(vertices, at, plane as int32) >= 0.0)) {
			return false;
		}
	}
	return true;
}

// Cuts the triangle in the first three vertices and answers how many corners the rest has;
// clippedVertex reads them.
export function clipTriangle(
	vertices: Readonly<Span<float32>>,
	size: int32,
	depthClips: boolean,
): int32 {
	kept = [];
	for (let i = 0; i < size * 3; i++) {
		kept.push(vertices[i]);
	}
	for (let plane = 0; plane < planesOf(depthClips); plane++) {
		cut(size, plane as int32);
		const rest = next;
		next = [];
		kept = rest;
	}
	return kept.length / size;
}

function cut(size: int32, plane: int32): void {
	const count = kept.length / size;
	for (let v = 0; v < count; v++) {
		const from = v * size;
		const to = ((v + 1) % count) * size;
		const here = inside(kept, from, plane);
		const there = inside(kept, to, plane);
		if (here >= 0.0) {
			for (let i = 0; i < size; i++) {
				next.push(kept[from + i]);
			}
		}
		if (here >= 0.0 != there >= 0.0) {
			const share: float32 = here / (here - there);
			for (let i = 0; i < size; i++) {
				next.push(kept[from + i] + (kept[to + i] - kept[from + i]) * share);
			}
		}
	}
}

export function clippedVertex(v: int32, size: int32, to: Span<float32>): void {
	for (let i = 0; i < size; i++) {
		to[i] = kept[v * size + i];
	}
}
