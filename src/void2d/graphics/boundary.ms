import { Vec2, vec2 } from "../types";
import { FillTessellation } from "../fillTessellator";

export struct ResolvedFill {
	points: Vec2[];
	loopEnds: int32[];
	tris: int32[];
}

function crossOf(a: Vec2, b: Vec2): float32 { return a.x * b.y - a.y * b.x; }

function triangleSign(p: Readonly<Span<Vec2>>, a: int32, b: int32, c: int32): int32 {
	const pa: Vec2 = p[a];
	const area: float32 = crossOf(vec2(p[b].x - pa.x, p[b].y - pa.y), vec2(p[c].x - pa.x, p[c].y - pa.y));
	return area > 0.0 ? 1 : (area < 0.0 ? -1 : 0);
}

struct TriangleSide {
	lo: int32;
	hi: int32;
	tri: int32;
	from: int32;
	to: int32;
}

struct BoundaryEdge {
	from: int32;
	to: int32;
}

function turnAngle(p: Readonly<Span<Vec2>>, e: BoundaryEdge, next: BoundaryEdge): float64 {
	const din: Vec2 = vec2(p[e.to].x - p[e.from].x, p[e.to].y - p[e.from].y);
	const dout: Vec2 = vec2(p[next.to].x - p[next.from].x, p[next.to].y - p[next.from].y);
	return Math.atan2(crossOf(din, dout) as float64, (din.x * dout.x + din.y * dout.y) as float64);
}

function positiveSweepBetween(from: Vec2, to: Vec2): float64 {
	const a: float64 = Math.atan2(crossOf(from, to) as float64, (from.x * to.x + from.y * to.y) as float64);
	return a < 0.0 ? a + 6.283185307179586 : a;
}

// The three sides of every triangle, the sides two triangles share next to each other.
function triangleSides(triangles: Readonly<Span<int32>>): TriangleSide[] {
	const sides: TriangleSide[] = [];
	for (let t: int32 = 0; t < (triangles.length as int32) / 3; t++) {
		const a: int32 = triangles[t * 3];
		const b: int32 = triangles[t * 3 + 1];
		const c: int32 = triangles[t * 3 + 2];
		sides.push({ lo: a < b ? a : b, hi: a < b ? b : a, tri: t, from: a, to: b });
		sides.push({ lo: b < c ? b : c, hi: b < c ? c : b, tri: t, from: b, to: c });
		sides.push({ lo: c < a ? c : a, hi: c < a ? a : c, tri: t, from: c, to: a });
	}
	sides.sort((x, y) => x.lo != y.lo ? x.lo - y.lo : x.hi - y.hi);
	return sides;
}

// Where each run of equal sides starts, and the end of the last.
function sideRuns(sides: TriangleSide[]): int32[] {
	const runStart: int32[] = [];
	for (let i: int32 = 0; i < (sides.length as int32); i++) {
		if (i == 0 || sides[i].lo != sides[i - 1].lo || sides[i].hi != sides[i - 1].hi) {
			runStart.push(i);
		}
	}
	runStart.push(sides.length as int32);
	return runStart;
}

// Gives a triangle of no area the winding its neighbour across a shared side implies.
function settleSigns(sides: TriangleSide[], runStart: int32[], signs: int32[]): void {
	let settled: boolean = false;
	while (!settled) {
		settled = true;
		for (let r: int32 = 0; r + 1 < (runStart.length as int32); r++) {
			if (runStart[r + 1] - runStart[r] != 2) { continue; }
			const x: TriangleSide = sides[runStart[r]];
			const y: TriangleSide = sides[runStart[r] + 1];
			if ((signs[x.tri] == 0) == (signs[y.tri] == 0)) { continue; }
			const known: TriangleSide = signs[x.tri] != 0 ? x : y;
			const open: TriangleSide = signs[x.tri] != 0 ? y : x;
			const sameWay: boolean = known.from == open.from;
			signs[open.tri] = sameWay ? -signs[known.tri] : signs[known.tri];
			settled = false;
		}
	}
}

function boundaryEdges(sides: TriangleSide[], runStart: int32[], signs: int32[]): BoundaryEdge[] {
	const edges: BoundaryEdge[] = [];
	for (let r: int32 = 0; r + 1 < (runStart.length as int32); r++) {
		if (runStart[r + 1] - runStart[r] != 1) { continue; }
		const side: TriangleSide = sides[runStart[r]];
		const sign: int32 = signs[side.tri];
		if (sign == 0) { continue; }
		edges.push(sign > 0 ? { from: side.from, to: side.to } : { from: side.to, to: side.from });
	}
	return edges;
}

// The boundary as loops of vertices, each leaving a vertex by the edge that turns most.
function boundaryLoops(p: Readonly<Span<Vec2>>, edges: BoundaryEdge[]): int32[][] {
	const used: boolean[] = [];
	const outgoing: int32[][] = [];
	for (let v: int32 = 0; v < (p.length as int32); v++) { outgoing.push([]); }
	for (let k: int32 = 0; k < (edges.length as int32); k++) {
		outgoing[edges[k].from].push(k);
		used.push(false);
	}
	const loops: int32[][] = [];
	for (let first: int32 = 0; first < (edges.length as int32); first++) {
		if (used[first]) { continue; }
		const loop: int32[] = [];
		let at: int32 = first;
		while (true) {
			used[at] = true;
			loop.push(edges[at].from);
			let next: int32 = -1;
			let best: float64 = -10.0;
			for (const k of outgoing[edges[at].to]) {
				const turn: float64 = turnAngle(p, edges[at], edges[k]);
				if (turn > best) {
					best = turn;
					next = k;
				}
			}
			if (next == first) { break; }
			if (next < 0 || used[next]) {
				console.log(`void2d: fill boundary broke at vertex ${edges[at].to}: the sweep's ` +
					"triangles do not close");
				unreachable;
			}
			at = next;
		}
		loops.push(loop);
	}
	return loops;
}

function firstOuterLoop(p: Readonly<Span<Vec2>>, loops: int32[][]): int32 {
	for (let k: int32 = 0; k < (loops.length as int32); k++) {
		let area: float32 = 0.0;
		const loop: int32[] = loops[k];
		for (let i: int32 = 0; i < (loop.length as int32); i++) {
			area = area + crossOf(p[loop[i]], p[loop[(i + 1) % (loop.length as int32)]]);
		}
		if (area > 0.0) { return k; }
	}
	return -1;
}

// Fringe the resolved region's boundary, never the input edges, as Skia f52da78e does
// (GrAATriangulator.cpp:154 removeNonBoundaryEdges, :586 extractBoundary).
export function fillBoundary(fill: FillTessellation): ResolvedFill {
	const p: Vec2[] = fill.positions;
	const triCount: int32 = (fill.triangles.length as int32) / 3;
	const sides: TriangleSide[] = triangleSides(fill.triangles);
	const runStart: int32[] = sideRuns(sides);
	const signs: int32[] = [];
	for (let t: int32 = 0; t < triCount; t++) {
		signs.push(triangleSign(
			p, fill.triangles[t * 3], fill.triangles[t * 3 + 1], fill.triangles[t * 3 + 2],
		));
	}
	settleSigns(sides, runStart, signs);
	const loops: int32[][] = boundaryLoops(p, boundaryEdges(sides, runStart, signs));
	const outer: int32 = firstOuterLoop(p, loops);
	const points: Vec2[] = [];
	const loopEnds: int32[] = [];
	const corners: int32[][] = [];
	for (let v: int32 = 0; v < (p.length as int32); v++) { corners.push([]); }
	const prevOf: int32[] = [];
	const nextOf: int32[] = [];
	for (let j: int32 = 0; j < (loops.length as int32); j++) {
		const k: int32 = j == 0 ? outer : (j <= outer ? j - 1 : j);
		if (k < 0) { break; }
		const loop: int32[] = loops[k];
		const size: int32 = loop.length as int32;
		for (let i: int32 = 0; i < size; i++) {
			corners[loop[i]].push(points.length as int32);
			prevOf.push(loop[(i + size - 1) % size]);
			nextOf.push(loop[(i + 1) % size]);
			points.push(p[loop[i]]);
		}
		loopEnds.push(points.length as int32);
	}
	const interior: int32[] = [];
	for (let v: int32 = 0; v < (p.length as int32); v++) {
		interior.push(-1);
		if ((corners[v].length as int32) == 0) {
			interior[v] = points.length as int32;
			points.push(p[v]);
		}
	}
	const tris: int32[] = [];
	for (let t: int32 = 0; t < triCount; t++) {
		for (let c: int32 = 0; c < 3; c++) {
			const v: int32 = fill.triangles[t * 3 + c];
			const own: int32[] = corners[v];
			if ((own.length as int32) == 0) {
				tris.push(interior[v]);
				continue;
			}
			let pick: int32 = own[0];
			if ((own.length as int32) > 1) {
				const a: Vec2 = p[fill.triangles[t * 3 + (c + 1) % 3]];
				const b: Vec2 = p[fill.triangles[t * 3 + (c + 2) % 3]];
				const toward: Vec2 = vec2((a.x + b.x) * 0.5 - p[v].x, (a.y + b.y) * 0.5 - p[v].y);
				for (const corner of own) {
					const out: Vec2 = vec2(p[nextOf[corner]].x - p[v].x, p[nextOf[corner]].y - p[v].y);
					const back: Vec2 = vec2(p[prevOf[corner]].x - p[v].x, p[prevOf[corner]].y - p[v].y);
					if (positiveSweepBetween(out, toward) <= positiveSweepBetween(out, back)) {
						pick = corner;
						break;
					}
				}
			}
			tris.push(pick);
		}
	}
	return { points: points, loopEnds: loopEnds, tris: tris };
}
