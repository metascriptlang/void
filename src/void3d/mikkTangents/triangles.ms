import { SORT_SEED, nextSeed } from "./random";
import {
	MikkVec3, magnitude, notZero, positionOf, texCoordOf, vadd, veq, vscale, vsub,
} from "./vectors";

const MARK_DEGENERATE: int32 = 1;
export const GROUP_WITH_ANY: int32 = 4;
export const ORIENT_PRESERVING: int32 = 8;

export struct TriInfos {
	neighbors: Vec<int32>;
	assigned: Vec<int32>;
	vOs: Vec<MikkVec3>;
	vOt: Vec<MikkVec3>;
	magS: Vec<float32>;
	magT: Vec<float32>;
	orgFace: Vec<int32>;
	flags: Vec<int32>;
}

struct EdgeRef {
	i0: int32;
	i1: int32;
	edge: int32;
}

// The corner, 0 to 2, at which `triangle` holds `value`, or -1.
@inline export function cornerHolding(
	corners: Readonly<Span<int32>>, triangle: int32, value: int32,
): int32 {
	if (corners[3 * triangle] == value) { return 0; }
	if (corners[3 * triangle + 1] == value) { return 1; }
	return corners[3 * triangle + 2] == value ? 2 : -1;
}

export function newTriInfos(count: int32): TriInfos {
	let tris: TriInfos = {
		neighbors: new Array(count * 3),
		assigned: new Array(count * 3),
		vOs: [],
		vOt: [],
		magS: new Array(count),
		magT: new Array(count),
		orgFace: new Array(count),
		flags: new Array(count),
	};
	for (let f = 0; f < count; f++) {
		tris.vOs.push({ x: 0.0, y: 0.0, z: 0.0 });
		tris.vOt.push({ x: 0.0, y: 0.0, z: 0.0 });
	}
	for (let i = 0; i < count * 3; i++) {
		tris.neighbors[i] = -1;
		tris.assigned[i] = -1;
	}
	return tris;
}

export function markDegenerates(
	ref tris: TriInfos,
	triList: Readonly<Span<int32>>,
	attributes: Readonly<Span<float32>>,
	triangleCount: int32,
): int32 {
	let degenerates = 0;
	for (let t = 0; t < triangleCount; t++) {
		const p0 = positionOf(attributes, triList[t * 3]);
		const p1 = positionOf(attributes, triList[t * 3 + 1]);
		const p2 = positionOf(attributes, triList[t * 3 + 2]);
		if (veq(p0, p1) || veq(p0, p2) || veq(p1, p2)) {
			tris.flags[t] |= MARK_DEGENERATE;
			degenerates++;
		}
	}
	return degenerates;
}

function swapTriangles(ref tris: TriInfos, triList: Span<int32>, a: int32, b: int32): void {
	for (let i = 0; i < 3; i++) {
		const index = triList[a * 3 + i];
		triList[a * 3 + i] = triList[b * 3 + i];
		triList[b * 3 + i] = index;
	}
	const face = tris.orgFace[a];
	tris.orgFace[a] = tris.orgFace[b];
	tris.orgFace[b] = face;
	const flag = tris.flags[a];
	tris.flags[a] = tris.flags[b];
	tris.flags[b] = flag;
}

export function degenPrologue(
	ref tris: TriInfos,
	triList: Span<int32>,
	goodCount: int32,
	totalCount: int32,
): void {
	let nextGood = 1;
	let t = 0;
	let stillFindingGoodOnes = true;
	while (t < goodCount && stillFindingGoodOnes) {
		if ((tris.flags[t] & MARK_DEGENERATE) == 0) {
			if (nextGood < t + 2) { nextGood = t + 2; }
		} else {
			let justADegenerate = true;
			while (justADegenerate && nextGood < totalCount) {
				if ((tris.flags[nextGood] & MARK_DEGENERATE) == 0) {
					justADegenerate = false;
				} else {
					nextGood++;
				}
			}

			const t1 = nextGood;
			nextGood++;
			if (!justADegenerate) {
				swapTriangles(tris, triList, t, t1);
			} else {
				stillFindingGoodOnes = false;
			}
		}

		if (stillFindingGoodOnes) { t++; }
	}
}

export function initTriInfo(
	ref tris: TriInfos,
	triList: Span<int32>,
	attributes: Readonly<Span<float32>>,
	triangleCount: int32,
): void {
	for (let f = 0; f < triangleCount; f++) {
		tris.flags[f] |= GROUP_WITH_ANY;
	}

	for (let f = 0; f < triangleCount; f++) {
		const v1 = positionOf(attributes, triList[f * 3]);
		const v2 = positionOf(attributes, triList[f * 3 + 1]);
		const v3 = positionOf(attributes, triList[f * 3 + 2]);
		const t1 = texCoordOf(attributes, triList[f * 3]);
		const t2 = texCoordOf(attributes, triList[f * 3 + 1]);
		const t3 = texCoordOf(attributes, triList[f * 3 + 2]);

		const t21x: float32 = t2.x - t1.x;
		const t21y: float32 = t2.y - t1.y;
		const t31x: float32 = t3.x - t1.x;
		const t31y: float32 = t3.y - t1.y;
		const d1 = vsub(v2, v1);
		const d2 = vsub(v3, v1);

		const fSignedAreaSTx2: float32 = t21x * t31y - t21y * t31x;
		const vOs = vsub(vscale(t31y, d1), vscale(t21y, d2));
		const vOt = vadd(vscale(-t31x, d1), vscale(t21x, d2));

		if (fSignedAreaSTx2 > 0) { tris.flags[f] |= ORIENT_PRESERVING; }

		if (notZero(fSignedAreaSTx2)) {
			const fAbsArea = Math.abs(fSignedAreaSTx2 as float64) as float32;
			const fLenOs = vOs.magnitude();
			const fLenOt = vOt.magnitude();
			const fS: float32 = (tris.flags[f] & ORIENT_PRESERVING) == 0 ? -1.0 : 1.0;
			if (notZero(fLenOs)) { tris.vOs[f] = vscale(fS / fLenOs, vOs); }
			if (notZero(fLenOt)) { tris.vOt[f] = vscale(fS / fLenOt, vOt); }

			tris.magS[f] = fLenOs / fAbsArea;
			tris.magT[f] = fLenOt / fAbsArea;

			if (notZero(tris.magS[f]) && notZero(tris.magT[f])) {
				tris.flags[f] &= ~GROUP_WITH_ANY;
			}
		}
	}

	buildNeighbors(tris, triList, triangleCount);
}

function edgeOf(triList: Readonly<Span<int32>>, at: int32, i0In: int32, i1In: int32): EdgeRef {
	if (triList[at] == i0In || triList[at] == i1In) {
		if (triList[at + 1] == i0In || triList[at + 1] == i1In) {
			return { i0: triList[at], i1: triList[at + 1], edge: 0 };
		}
		return { i0: triList[at + 2], i1: triList[at], edge: 2 };
	}
	return { i0: triList[at + 1], i1: triList[at + 2], edge: 1 };
}

function swapEdges(edges: Span<int32>, a: int32, b: int32): void {
	for (let c = 0; c < 3; c++) {
		const swapped = edges[a * 3 + c];
		edges[a * 3 + c] = edges[b * 3 + c];
		edges[b * 3 + c] = swapped;
	}
}

function quickSortEdges(
	edges: Span<int32>,
	iLeft: int32,
	iRight: int32,
	channel: int32,
	seedIn: uint32,
): void {
	const elems = iRight - iLeft + 1;
	if (elems < 2) { return; }
	if (elems == 2) {
		if (edges[iLeft * 3 + channel] > edges[iRight * 3 + channel]) {
			swapEdges(edges, iLeft, iRight);
		}
		return;
	}

	const seed = nextSeed(seedIn);
	let iL = iLeft;
	let iR = iRight;
	const index = (seed % ((iR - iL + 1) as uint32)) as int32;
	const iMid = edges[(index + iL) * 3 + channel];

	do {
		while (edges[iL * 3 + channel] < iMid) { iL++; }
		while (edges[iR * 3 + channel] > iMid) { iR--; }

		if (iL <= iR) {
			swapEdges(edges, iL, iR);
			iL++;
			iR--;
		}
	} while (iL <= iR);

	if (iLeft < iR) { quickSortEdges(edges, iLeft, iR, channel, seed); }
	if (iL < iRight) { quickSortEdges(edges, iL, iRight, channel, seed); }
}

function buildNeighbors(
	ref tris: TriInfos,
	triList: Readonly<Span<int32>>,
	triangleCount: int32,
): void {
	let edges: Vec<int32> = new Array(triangleCount * 9);
	for (let f = 0; f < triangleCount; f++) {
		for (let i = 0; i < 3; i++) {
			const i0 = triList[f * 3 + i];
			const i1 = triList[f * 3 + (i < 2 ? i + 1 : 0)];
			edges[(f * 3 + i) * 3] = i0 < i1 ? i0 : i1;
			edges[(f * 3 + i) * 3 + 1] = !(i0 < i1) ? i0 : i1;
			edges[(f * 3 + i) * 3 + 2] = f;
		}
	}

	const entries = triangleCount * 3;
	quickSortEdges(edges, 0, entries - 1, 0, SORT_SEED);

	let curStartIndex = 0;
	for (let i = 1; i < entries; i++) {
		if (edges[curStartIndex * 3] != edges[i * 3]) {
			const iL = curStartIndex;
			curStartIndex = i;
			quickSortEdges(edges, iL, i - 1, 1, SORT_SEED);
		}
	}

	curStartIndex = 0;
	for (let i = 1; i < entries; i++) {
		if (edges[curStartIndex * 3] != edges[i * 3] ||
			edges[curStartIndex * 3 + 1] != edges[i * 3 + 1]) {
			const iL = curStartIndex;
			curStartIndex = i;
			quickSortEdges(edges, iL, i - 1, 2, SORT_SEED);
		}
	}

	for (let i = 0; i < entries; i++) {
		const i0 = edges[i * 3];
		const i1 = edges[i * 3 + 1];
		const f = edges[i * 3 + 2];

		const edgeA = edgeOf(triList, f * 3, i0, i1);
		if (tris.neighbors[f * 3 + edgeA.edge] != -1) { continue; }

		let j = i + 1;
		let notFound = true;
		let edgeNumB = 0;
		while (j < entries && i0 == edges[j * 3] && i1 == edges[j * 3 + 1] && notFound) {
			const t = edges[j * 3 + 2];
			const flipped = edgeOf(triList, t * 3, edges[j * 3], edges[j * 3 + 1]);
			edgeNumB = flipped.edge;
			const unassignedB = tris.neighbors[t * 3 + edgeNumB] == -1;
			if (edgeA.i0 == flipped.i1 && edgeA.i1 == flipped.i0 && unassignedB) {
				notFound = false;
			} else {
				j++;
			}
		}

		if (!notFound) {
			const t = edges[j * 3 + 2];
			tris.neighbors[f * 3 + edgeA.edge] = t;
			tris.neighbors[t * 3 + edgeNumB] = f;
		}
	}
}
