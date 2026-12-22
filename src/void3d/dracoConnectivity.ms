// Draco's triangles (draco.ms): mesh/corner_table.h, mesh/mesh_attribute_corner_table.cc,
// compression/mesh/mesh_edgebreaker_decoder_impl.cc, its standard and valence traversals and
// compression/mesh/traverser/ of google/draco d6c1acf, without what bitstreams before 2.2 need.
// Copyright 2016 The Draco Authors, Apache License 2.0: draco-LICENSE.txt.

import { DracoBits, DracoFlags, DracoReader, dracoSymbols } from "./dracoEntropy";

const NONE: int32 = -1;
const BROKEN = "its triangles are broken";

function filled(count: int32, value: int32): int32[] {
	const out: int32[] = new Array(count);
	for (let i: int32 = 0; i < count; i++) { out[i] = value; }
	return out;
}

function flags(count: int32): boolean[] {
	const out: boolean[] = new Array(count);
	for (let i: int32 = 0; i < count; i++) { out[i] = false; }
	return out;
}

function after(corner: int32): int32 {
	if (corner < 0) { return NONE; }
	return corner % 3 == 2 ? corner - 2 : corner + 1;
}

function before(corner: int32): int32 {
	if (corner < 0) { return NONE; }
	return corner % 3 == 0 ? corner + 2 : corner - 1;
}

// A corner is a triangle's index times three and one of its three places; a corner's opposite is the
// one across the edge it faces. An attribute with seams has a table of its own, whose edges on a seam
// have no opposite (MeshAttributeCornerTable).
export class DracoCorners {
	vertexOf: int32[];
	oppositeOf: int32[];
	// A corner of each vertex from which SwingRight reaches the others.
	leftMost: int32[] = [];

	constructor(corners: int32) {
		this.vertexOf = filled(corners, NONE);
		this.oppositeOf = filled(corners, NONE);
	}

	next(corner: int32): int32 { return after(corner); }

	previous(corner: int32): int32 { return before(corner); }

	opposite(corner: int32): int32 { return corner < 0 ? NONE : this.oppositeOf[corner]; }

	vertex(corner: int32): int32 { return corner < 0 ? NONE : this.vertexOf[corner]; }

	left(vertex: int32): int32 { return vertex < 0 ? NONE : this.leftMost[vertex]; }

	swingLeft(corner: int32): int32 { return after(this.opposite(after(corner))); }

	swingRight(corner: int32): int32 { return before(this.opposite(before(corner))); }

	// Whether each corner has its vertex; a broken mesh may leave one that no swing reached.
	isWhole(): boolean { return this.vertexOf.every((vertex: int32): boolean => vertex >= 0); }

	onBoundary(vertex: int32): boolean { return this.swingLeft(this.left(vertex)) < 0; }

	// VertexCornersIterator from `start`: its corners to the left, then those to its right.
	around(start: int32, visit: (corner: int32) => void): void {
		let corner = start;
		while (corner >= 0) {
			visit(corner);
			corner = this.swingLeft(corner);
			if (corner == start) { return; }
		}
		corner = this.swingRight(start);
		while (corner >= 0) {
			visit(corner);
			corner = this.swingRight(corner);
		}
	}
}

// The order in which one attribute decoder's values come, and which value each vertex takes
// (MeshAttributeIndicesEncodingData with the sequencer's point ids).
export class DracoOrder {
	points: int32[] = [];
	corners: int32[] = [];
	valueOf: int32[];

	constructor(vertices: int32) { this.valueOf = filled(vertices, 0); }
}

export class DracoSeams {
	table: DracoCorners;
	vertexOnSeam: boolean[];

	constructor(base: DracoCorners) {
		this.table = new DracoCorners(base.vertexOf.length as int32);
		this.table.oppositeOf = base.oppositeOf.slice();
		this.vertexOnSeam = flags(base.leftMost.length as int32);
	}

	// AddSeamEdge.
	add(base: DracoCorners, corner: int32): void {
		const across = base.opposite(corner);
		for (const side of [corner, across]) {
			if (side < 0) { continue; }
			this.table.oppositeOf[side] = NONE;
			this.vertexOnSeam[base.vertex(after(side))] = true;
			this.vertexOnSeam[base.vertex(before(side))] = true;
		}
	}

	// RecomputeVertices: a vertex becomes as many as the seams through it make of it.
	split(base: DracoCorners): boolean {
		const table = this.table;
		for (let vertex: int32 = 0; vertex < (base.leftMost.length as int32); vertex++) {
			const start = base.left(vertex);
			if (start < 0) { continue; }
			let first = start;
			if (this.vertexOnSeam[vertex]) {
				let corner = table.swingLeft(first);
				while (corner >= 0) {
					first = corner;
					corner = table.swingLeft(corner);
					if (corner == start) { return false; }
				}
			}
			table.leftMost.push(first);
			table.vertexOf[first] = (table.leftMost.length as int32) - 1;
			let corner = base.swingRight(first);
			while (corner >= 0 && corner != first) {
				if (table.opposite(after(corner)) < 0) { table.leftMost.push(corner); }
				table.vertexOf[corner] = (table.leftMost.length as int32) - 1;
				corner = base.swingRight(corner);
			}
		}
		return true;
	}
}

// EdgebreakerTopologyBitPattern.
const TOPOLOGY_C: int32 = 0;
const TOPOLOGY_S: int32 = 1;
const TOPOLOGY_L: int32 = 3;
const TOPOLOGY_R: int32 = 5;
const TOPOLOGY_E: int32 = 7;
const TOPOLOGY_INVALID: int32 = 9;
const BY_SYMBOL: readonly int32[] = [TOPOLOGY_C, TOPOLOGY_S, TOPOLOGY_L, TOPOLOGY_R, TOPOLOGY_E];

const VALENCE_LEAST: int32 = 2;
const VALENCE_MOST: int32 = 7;

// MeshEdgebreakerTraversalDecoder, and with contexts MeshEdgebreakerTraversalValenceDecoder.
class Traversal {
	private bits: DracoBits | null = null;
	private starts: DracoFlags;
	private seams: DracoFlags[] = [];
	private contexts: uint32[][] = [];
	private valences: int32[] = [];
	private context: int32 = NONE;
	private last: int32 = TOPOLOGY_E;

	constructor(reader: DracoReader) { this.starts = new DracoFlags(reader); }

	open(reader: DracoReader, byValence: boolean, faces: int32, vertices: int32, seamed: int32): boolean {
		if (!byValence) {
			const size = reader.count();
			this.bits = new DracoBits(reader);
			reader.skip(size);
		}
		if (!reader.ok() || !this.starts.open(reader)) { return false; }
		for (let i: int32 = 0; i < seamed; i++) {
			const seam = new DracoFlags(reader);
			if (!seam.open(reader)) { return false; }
			this.seams.push(seam);
		}
		if (!byValence) { return true; }
		this.valences = filled(vertices, 0);
		for (let valence = VALENCE_LEAST; valence <= VALENCE_MOST; valence++) {
			const count = reader.count();
			if (count > faces) { return reader.fail(BROKEN); }
			this.contexts.push(dracoSymbols(reader, count, 1));
			if (!reader.ok()) { return false; }
		}
		return true;
	}

	symbol(): int32 {
		const bits = this.bits;
		if (bits !== null) {
			return bits.take(1) == 0 ? TOPOLOGY_C : (bits.take(2) as int32) * 2 + 1;
		}
		if (this.context >= 0) {
			const left = this.contexts[this.context];
			const symbol = left.length > 0 ? left.pop()! : 5;
			this.last = symbol > 4 ? TOPOLOGY_INVALID : BY_SYMBOL[symbol as int32];
		}
		return this.last;
	}

	// NewActiveCornerReached: the valence of the vertex after the active corner foretells the next symbol.
	reached(table: DracoCorners, corner: int32): void {
		if (this.bits !== null) { return; }
		const next = table.vertex(after(corner));
		const previous = table.vertex(before(corner));
		const wide = this.last == TOPOLOGY_E;
		if (this.last != TOPOLOGY_C && this.last != TOPOLOGY_S) {
			this.valences[table.vertex(corner)] += wide ? 2 : 1;
		}
		this.valences[next] += wide || this.last == TOPOLOGY_L ? 2 : 1;
		this.valences[previous] += wide || this.last == TOPOLOGY_R ? 2 : 1;
		this.context = Math.min(VALENCE_MOST, Math.max(VALENCE_LEAST, this.valences[next])) - VALENCE_LEAST;
	}

	merge(into: int32, from: int32): void {
		if (this.bits === null) { this.valences[into] += this.valences[from]; }
	}

	startsInside(): boolean { return this.starts.next(); }

	seam(index: int32): boolean { return this.seams[index].next(); }
}

struct TopologySplit {
	source: int32;
	split: int32;
	right: boolean;
}

// MeshEdgebreakerDecoderImpl: the triangles, and one table for each set of attributes with seams.
export class DracoTriangles {
	table: DracoCorners;
	seams: DracoSeams[] = [];
	indices: int32[] = [];
	points: int32 = 0;
	private reader: DracoReader;
	private splits: TopologySplit[] = [];
	private onHole: boolean[] = [];

	constructor(reader: DracoReader, corners: int32) {
		this.reader = reader;
		this.table = new DracoCorners(corners);
	}

	// DecodeConnectivity.
	open(byValence: boolean): boolean {
		const reader = this.reader;
		const faces = (this.table.vertexOf.length as int32) / 3;
		const vertices = reader.count();
		const counted = reader.count();
		if (reader.ok() && counted != faces) {
			return reader.fail(`it holds ${counted} triangles and its accessor counts ${faces}`);
		}
		const seamed = reader.byte();
		const symbols = reader.count();
		const splitSymbols = reader.count();
		if (!reader.ok()) { return false; }
		const edges = (vertices as int64) * ((vertices as int64) - 1) / 2;
		if (vertices > faces * 3 || edges < (3 * (faces as int64)) / 2 || symbols > faces ||
			faces - symbols > symbols / 3 || splitSymbols > symbols) {
			return reader.fail(BROKEN);
		}
		if (!this.readSplits(symbols)) { return false; }
		const traversal = new Traversal(reader);
		if (!traversal.open(reader, byValence, faces, vertices + splitSymbols, seamed)) { return false; }
		this.onHole = new Array(vertices + splitSymbols);
		for (let i: int32 = 0; i < vertices + splitSymbols; i++) { this.onHole[i] = true; }
		const connected = this.connect(traversal, symbols, seamed == 0);
		if (connected < 0) { return reader.fail(BROKEN); }
		if (!this.findSeams(traversal, seamed)) { return reader.fail(BROKEN); }
		if (seamed == 0) {
			this.indices = this.table.vertexOf;
			this.points = connected;
			return true;
		}
		return this.countPoints() ? true : reader.fail(BROKEN);
	}

	// DecodeHoleAndTopologySplitEvents.
	private readSplits(symbols: int32): boolean {
		const reader = this.reader;
		const count = reader.count();
		if (count > symbols) { return reader.fail(BROKEN); }
		let source: int64 = 0;
		for (let i: int32 = 0; i < count && reader.ok(); i++) {
			source += reader.count();
			const back = reader.count();
			if (source >= symbols || back > source) { return reader.fail(BROKEN); }
			this.splits.push({ source: source as int32, split: (source - back) as int32, right: false });
		}
		if (count == 0 || !reader.ok()) { return reader.ok(); }
		const bits = new DracoBits(reader);
		for (let i: int32 = 0; i < count; i++) { this.splits[i].right = bits.take(1) != 0; }
		reader.pos = bits.end();
		return true;
	}

	private join(a: int32, b: int32): void {
		this.table.oppositeOf[a] = b;
		this.table.oppositeOf[b] = a;
	}

	// Whether every corner is there, faces nothing yet and differs from the others.
	private open2(a: int32, b: int32): boolean {
		return a >= 0 && b >= 0 && a != b && this.table.oppositeOf[a] < 0 && this.table.oppositeOf[b] < 0;
	}

	// The triangles from the symbols, the last one the encoder wrote first; answers the number of
	// vertices, or -1.
	private connect(traversal: Traversal, symbols: int32, compact: boolean): int32 {
		const table = this.table;
		const vertexOf = table.vertexOf;
		const leftMost = table.leftMost;
		const most = this.onHole.length as int32;
		const active: int32[] = [];
		const splitActive: Map<int32, int32> = new Map<int32, int32>();
		const merged: int32[] = [];
		let faces: int32 = 0;
		for (let index: int32 = 0; index < symbols; index++) {
			const corner = 3 * faces;
			faces++;
			const symbol = traversal.symbol();
			let mayInterrupt = false;
			if (symbol == TOPOLOGY_E) {
				if ((leftMost.length as int32) + 3 > most) { return NONE; }
				for (let i: int32 = 0; i < 3; i++) {
					vertexOf[corner + i] = leftMost.length as int32;
					leftMost.push(corner + i);
				}
				active.push(corner);
				mayInterrupt = true;
			} else if (active.length == 0) {
				return NONE;
			} else if (symbol == TOPOLOGY_C) {
				const a = active[active.length - 1];
				const middle = table.vertex(after(a));
				const b = after(table.left(middle));
				if (!this.open2(a, b)) { return NONE; }
				const beforeA = table.vertex(before(a));
				const afterB = table.vertex(after(b));
				if (middle == beforeA || middle == afterB) { return NONE; }
				this.join(a, corner + 1);
				this.join(b, corner + 2);
				vertexOf[corner] = middle;
				vertexOf[corner + 1] = afterB;
				vertexOf[corner + 2] = beforeA;
				leftMost[beforeA] = corner + 2;
				this.onHole[middle] = false;
				active[active.length - 1] = corner;
			} else if (symbol == TOPOLOGY_R || symbol == TOPOLOGY_L) {
				const a = active[active.length - 1];
				if (table.oppositeOf[a] >= 0 || (leftMost.length as int32) + 1 > most) { return NONE; }
				const right = symbol == TOPOLOGY_R;
				const across = right ? corner + 2 : corner + 1;
				const cornerLeft = right ? corner + 1 : corner;
				const cornerRight = right ? corner : corner + 2;
				this.join(across, a);
				vertexOf[across] = leftMost.length as int32;
				leftMost.push(across);
				const beforeA = table.vertex(before(a));
				vertexOf[cornerRight] = beforeA;
				leftMost[beforeA] = cornerRight;
				vertexOf[cornerLeft] = table.vertex(after(a));
				active[active.length - 1] = corner;
				mayInterrupt = true;
			} else if (symbol == TOPOLOGY_S) {
				const b = active[active.length - 1];
				active.pop();
				const resumed = splitActive.get(index);
				if (resumed !== null) { active.push(resumed); }
				if (active.length == 0) { return NONE; }
				const a = active[active.length - 1];
				if (!this.open2(a, b)) { return NONE; }
				this.join(a, corner + 2);
				this.join(b, corner + 1);
				const kept = table.vertex(before(a));
				vertexOf[corner] = kept;
				vertexOf[corner + 1] = table.vertex(after(a));
				const beforeB = table.vertex(before(b));
				vertexOf[corner + 2] = beforeB;
				leftMost[beforeB] = corner + 2;
				const first = after(b);
				const gone = table.vertex(first);
				traversal.merge(kept, gone);
				leftMost[kept] = leftMost[gone];
				let moved = first;
				while (moved >= 0) {
					vertexOf[moved] = kept;
					moved = table.swingLeft(moved);
					if (moved == first) { return NONE; }
				}
				leftMost[gone] = NONE;
				if (compact) { merged.push(gone); }
				active[active.length - 1] = corner;
			} else {
				return NONE;
			}
			const top = active[active.length - 1];
			traversal.reached(table, top);
			if (mayInterrupt && !this.resume(symbols, index, top, splitActive)) { return NONE; }
		}
		if (!this.close(traversal, active, faces)) { return NONE; }
		return this.fillGaps(merged);
	}

	// Remembers where a later S symbol picks up, for the splits that happened at this one.
	private resume(symbols: int32, index: int32, top: int32, splitActive: Map<int32, int32>): boolean {
		const encoded = symbols - index - 1;
		while (this.splits.length > 0) {
			const last = this.splits[this.splits.length - 1];
			if (last.source > encoded) { return false; }
			if (last.source != encoded) { return true; }
			this.splits.pop();
			splitActive.set(symbols - last.split - 1, last.right ? after(top) : before(top));
		}
		return true;
	}

	// The triangle each part started from, when the encoder started inside.
	private close(traversal: Traversal, active: int32[], built: int32): boolean {
		const table = this.table;
		let corner = 3 * built;
		while (active.length > 0) {
			const a = active[active.length - 1];
			active.pop();
			if (!traversal.startsInside()) { continue; }
			if (corner >= (table.vertexOf.length as int32)) { return false; }
			const afterA = table.vertex(after(a));
			const b = after(table.left(afterA));
			const afterB = table.vertex(after(b));
			const c = after(table.left(afterB));
			if (!this.open2(a, b) || !this.open2(b, c) || !this.open2(a, c)) { return false; }
			this.join(corner, a);
			this.join(corner + 1, b);
			this.join(corner + 2, c);
			table.vertexOf[corner] = afterB;
			table.vertexOf[corner + 1] = table.vertex(after(c));
			table.vertexOf[corner + 2] = afterA;
			for (let i: int32 = 0; i < 3; i++) { this.onHole[table.vertexOf[corner + i]] = false; }
			corner += 3;
		}
		return corner == (table.vertexOf.length as int32);
	}

	// Moves the last vertices into the places of those that merged away.
	private fillGaps(merged: int32[]): int32 {
		const table = this.table;
		let vertices = table.leftMost.length as int32;
		for (const gap of merged) {
			while (vertices > 0 && table.leftMost[vertices - 1] < 0) { vertices--; }
			const last = vertices - 1;
			if (last < gap) { continue; }
			const vertexOf = table.vertexOf;
			table.around(table.leftMost[last], (corner: int32): void => { vertexOf[corner] = gap; });
			table.leftMost[gap] = table.leftMost[last];
			table.leftMost[last] = NONE;
			this.onHole[gap] = this.onHole[last];
			this.onHole[last] = false;
			vertices--;
		}
		return vertices;
	}

	// DecodeAttributeConnectivitiesOnFace for every face.
	private findSeams(traversal: Traversal, seamed: int32): boolean {
		const table = this.table;
		for (let i: int32 = 0; i < seamed; i++) { this.seams.push(new DracoSeams(table)); }
		if (seamed == 0) { return true; }
		for (let face: int32 = 0; face < (table.vertexOf.length as int32); face += 3) {
			for (const corner of [face, face + 1, face + 2]) {
				const across = table.oppositeOf[corner];
				if (across >= 0 && across < face) { continue; }
				for (let i: int32 = 0; i < seamed; i++) {
					if (across < 0 || traversal.seam(i)) { this.seams[i].add(table, corner); }
				}
			}
		}
		return this.seams.every((seams: DracoSeams): boolean => seams.split(table));
	}

	// AssignPointsToCorners: a point is a vertex as every attribute sees it.
	private countPoints(): boolean {
		const table = this.table;
		const pointOf = filled(table.vertexOf.length as int32, 0);
		const seams = this.seams;
		const together = (a: int32, b: int32): boolean =>
			seams.every((each: DracoSeams): boolean => each.table.vertexOf[a] == each.table.vertexOf[b]);
		for (let vertex: int32 = 0; vertex < (table.leftMost.length as int32); vertex++) {
			const start = table.leftMost[vertex];
			if (start < 0) { continue; }
			const first = this.onHole[vertex] ? start : this.firstPoint(vertex, start);
			if (first < 0) { return false; }
			pointOf[first] = this.points;
			this.points++;
			let previous = first;
			let corner = table.swingRight(first);
			while (corner >= 0 && corner != first) {
				if (!together(corner, previous)) { this.points++; }
				pointOf[corner] = this.points - 1;
				previous = corner;
				corner = table.swingRight(corner);
			}
		}
		this.indices = pointOf;
		return true;
	}

	// The first corner past a seam through `vertex`, or `start` when none runs through it.
	private firstPoint(vertex: int32, start: int32): int32 {
		for (const seams of this.seams) {
			if (!seams.vertexOnSeam[vertex]) { continue; }
			const own = seams.table.vertexOf[start];
			let corner = this.table.swingRight(start);
			while (corner != start) {
				if (corner < 0) { return NONE; }
				if (seams.table.vertexOf[corner] != own) { return corner; }
				corner = this.table.swingRight(corner);
			}
		}
		return start;
	}
}

// What both traversers share (TraverserBase): what was seen, and what a new vertex adds to the order.
class Walk {
	table: DracoCorners;
	order: DracoOrder;
	private indices: int32[];
	private seenFace: boolean[];
	private seenVertex: boolean[];

	constructor(table: DracoCorners, indices: int32[]) {
		this.table = table;
		this.indices = indices;
		this.order = new DracoOrder(table.leftMost.length as int32);
		this.seenFace = flags((indices.length as int32) / 3);
		this.seenVertex = flags(table.leftMost.length as int32);
	}

	done(corner: int32): boolean { return corner < 0 || this.seenFace[corner / 3]; }

	enter(corner: int32): void { this.seenFace[corner / 3] = true; }

	isNew(corner: int32): boolean { return !this.seenVertex[this.table.vertexOf[corner]]; }

	see(corner: int32): void {
		if (!this.isNew(corner)) { return; }
		const vertex = this.table.vertexOf[corner];
		this.seenVertex[vertex] = true;
		this.order.valueOf[vertex] = this.order.corners.length as int32;
		this.order.corners.push(corner);
		this.order.points.push(this.indices[corner]);
	}
}

// DepthFirstTraverser over every face.
export function dracoDepthFirst(table: DracoCorners, indices: int32[]): DracoOrder {
	const walk = new Walk(table, indices);
	const stack: int32[] = [];
	for (let face: int32 = 0; face < (indices.length as int32); face += 3) {
		if (walk.done(face)) { continue; }
		stack.push(face);
		walk.see(after(face));
		walk.see(before(face));
		while (stack.length > 0) {
			let corner = stack[stack.length - 1];
			stack.pop();
			while (!walk.done(corner)) {
				walk.enter(corner);
				const right = table.opposite(after(corner));
				if (walk.isNew(corner)) {
					walk.see(corner);
					if (!table.onBoundary(table.vertexOf[corner])) {
						corner = right;
						continue;
					}
				}
				const left = table.opposite(before(corner));
				if (walk.done(right)) {
					corner = left;
				} else {
					if (!walk.done(left)) { stack.push(left); }
					corner = right;
				}
			}
		}
	}
	return walk.order;
}

const PRIORITIES: int32 = 3;

// MaxPredictionDegreeTraverser over every face: vertices with more known neighbours come first.
export function dracoByDegree(table: DracoCorners, indices: int32[]): DracoOrder {
	const walk = new Walk(table, indices);
	const degrees = filled(table.leftMost.length as int32, 0);
	const stacks: int32[][] = [[], [], []];
	let best: int32 = 0;
	const priorityOf = (corner: int32): int32 => {
		if (!walk.isNew(corner)) { return 0; }
		const vertex = table.vertexOf[corner];
		degrees[vertex]++;
		return degrees[vertex] > 1 ? 1 : 2;
	};
	for (let face: int32 = 0; face < (indices.length as int32); face += 3) {
		stacks[0].push(face);
		best = 0;
		walk.see(after(face));
		walk.see(before(face));
		walk.see(face);
		while (best < PRIORITIES) {
			if (stacks[best].length == 0) { best++; continue; }
			let corner = stacks[best][stacks[best].length - 1];
			stacks[best].pop();
			if (walk.done(corner)) { continue; }
			while (true) {
				walk.enter(corner);
				walk.see(corner);
				const right = table.opposite(after(corner));
				const left = table.opposite(before(corner));
				const rightDone = walk.done(right);
				if (!walk.done(left)) {
					const priority = priorityOf(left);
					if (rightDone && priority <= best) { corner = left; continue; }
					stacks[priority].push(left);
					best = Math.min(best, priority);
				}
				if (!rightDone) {
					const priority = priorityOf(right);
					if (priority <= best) { corner = right; continue; }
					stacks[priority].push(right);
				}
				break;
			}
		}
	}
	return walk.order;
}
