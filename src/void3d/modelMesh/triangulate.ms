import { crossed, dotted, lengthOf, minus, plus, Real3, real3, scaled, ZERO3 } from "../modelMath";
import { ModelMesh } from "./mesh";

function pointOf(mesh: ModelMesh, corner: int32): Real3 {
	const at = mesh.corners[corner] * 3;
	return real3(
		mesh.points[at] as float64,
		mesh.points[at + 1] as float64,
		mesh.points[at + 2] as float64,
	);
}

// Twice the face's area, along its normal.
export function areaOf(mesh: ModelMesh, face: int32): Real3 {
	const from = mesh.faces[face];
	const origin = pointOf(mesh, from);
	let area = ZERO3;
	for (let corner = from + 1; corner < mesh.faces[face + 1] - 1; corner++) {
		const side = minus(pointOf(mesh, corner), origin);
		area = plus(area, crossed(side, minus(pointOf(mesh, corner + 1), origin)));
	}
	return area;
}

// Reflex corners are tried against each ear; past this many tries per corner the rest is cut as it
// comes.
const TRIES_PER_CORNER: int64 = 4096;

// Pushes the face's triangles, as corners of the mesh.
export function triangulate(mesh: ModelMesh, face: int32, ref into: Vec<int32>): void {
	const from = mesh.faces[face];
	const count = mesh.faces[face + 1] - from;
	if (count < 3) { return; }
	if (count == 3) { pushTriangle(into, from, from + 1, from + 2); return; }
	if (count == 4) { splitQuad(mesh, from, into); return; }
	clipEars(flattened(mesh, face), from, into);
}

function pushTriangle(ref into: Vec<int32>, a: int32, b: int32, c: int32): void {
	into.push(a);
	into.push(b);
	into.push(c);
}

function unit(v: Real3): Real3 {
	const length = lengthOf(v);
	return length > 0.0 ? scaled(v, 1.0 / length) : ZERO3;
}

// Along the shorter diagonal, unless that one folds the quad and the other does not.
function splitQuad(mesh: ModelMesh, from: int32, ref into: Vec<int32>): void {
	const p0 = pointOf(mesh, from);
	const p1 = pointOf(mesh, from + 1);
	const p2 = pointOf(mesh, from + 2);
	const p3 = pointOf(mesh, from + 3);
	const a = minus(p2, p0);
	const b = minus(p3, p1);
	const agreeA = dotted(unit(crossed(a, minus(p1, p0))), unit(crossed(a, minus(p0, p3))));
	const agreeB = dotted(unit(crossed(b, minus(p1, p0))), unit(crossed(b, minus(p2, p1))));
	const alongA = agreeA < 0.0 || agreeB < 0.0 ? agreeA >= agreeB : dotted(a, a) <= dotted(b, b);
	if (alongA) {
		pushTriangle(into, from, from + 1, from + 2);
		pushTriangle(into, from + 2, from + 3, from);
	} else {
		pushTriangle(into, from + 1, from + 2, from + 3);
		pushTriangle(into, from + 3, from, from + 1);
	}
}

// xy per corner on the plane the face lies nearest to, turned so the face runs counter-clockwise.
function flattened(mesh: ModelMesh, face: int32): Vec<float64> {
	const area = areaOf(mesh, face);
	const alongX = Math.abs(area.x);
	const alongY = Math.abs(area.y);
	const alongZ = Math.abs(area.z);
	const drop: int32 = alongX > alongY && alongX > alongZ ? 0 : (alongY > alongZ ? 1 : 2);
	const facing = drop == 0 ? area.x : (drop == 1 ? area.y : area.z);
	const sign: float64 = facing < 0.0 ? -1.0 : 1.0;
	let flat: Vec<float64> = [];
	for (let corner = mesh.faces[face]; corner < mesh.faces[face + 1]; corner++) {
		const p = pointOf(mesh, corner);
		flat.push(drop == 0 ? p.y : (drop == 1 ? p.z : p.x));
		flat.push((drop == 0 ? p.z : (drop == 1 ? p.x : p.y)) * sign);
	}
	return flat;
}

function turnsLeft(flat: Readonly<Span<float64>>, a: int32, b: int32, c: int32): float64 {
	return (flat[b * 2] - flat[a * 2]) * (flat[c * 2 + 1] - flat[a * 2 + 1])
		- (flat[b * 2 + 1] - flat[a * 2 + 1]) * (flat[c * 2] - flat[a * 2]);
}

function sharesPlace(flat: Readonly<Span<float64>>, a: int32, b: int32): boolean {
	return flat[a * 2] == flat[b * 2] && flat[a * 2 + 1] == flat[b * 2 + 1];
}

function covers(flat: Readonly<Span<float64>>, a: int32, b: int32, c: int32, p: int32): boolean {
	if (sharesPlace(flat, a, p) || sharesPlace(flat, b, p) || sharesPlace(flat, c, p)) {
		return false;
	}
	return turnsLeft(flat, a, b, p) >= 0.0 && turnsLeft(flat, b, c, p) >= 0.0 &&
		turnsLeft(flat, c, a, p) >= 0.0;
}

function clipEars(flat: Readonly<Span<float64>>, from: int32, ref into: Vec<int32>): void {
	const count = (flat.length as int32) / 2;
	let next: Vec<int32> = new Array(count);
	let previous: Vec<int32> = new Array(count);
	for (let i = 0; i < count; i++) {
		next[i] = i + 1 < count ? i + 1 : 0;
		previous[i] = i > 0 ? i - 1 : count - 1;
	}
	let tries: int64 = (count as int64) * TRIES_PER_CORNER;
	let left = count;
	let at: int32 = 0;
	let passed: int32 = 0;
	while (left > 3) {
		const a = previous[at];
		const c = next[at];
		let ear = passed >= left;
		if (!ear && turnsLeft(flat, a, at, c) > 0.0) {
			ear = true;
			for (let p = next[c]; p != a && tries > 0; p = next[p]) {
				tries--;
				if (turnsLeft(flat, previous[p], p, next[p]) <= 0.0 && covers(flat, a, at, c, p)) {
					ear = false;
					break;
				}
			}
		}
		if (ear) {
			pushTriangle(into, from + a, from + at, from + c);
			next[a] = c;
			previous[c] = a;
			left--;
			passed = 0;
			at = next[c];
		} else {
			passed++;
			at = c;
		}
	}
	pushTriangle(into, from + previous[at], from + at, from + next[at]);
}
