// Draco's triangles (draco.ms): mesh/corner_table.h, mesh/mesh_attribute_corner_table.cc,
// compression/mesh/mesh_edgebreaker_decoder_impl.cc, its standard and valence traversals and
// compression/mesh/traverser/ of google/draco d6c1acf, without what bitstreams before 2.2 need.
// Copyright 2016 The Draco Authors, Apache License 2.0: draco-LICENSE.txt.

import { DracoBits, DracoReader } from "./dracoEntropy";
import {
	DracoCorners, DracoSeams, NONE, after, before, filled,
} from "./dracoConnectivity/corners";
import {
	BROKEN, TOPOLOGY_C, TOPOLOGY_E, TOPOLOGY_L, TOPOLOGY_R, TOPOLOGY_S, Traversal,
} from "./dracoConnectivity/traversal";

export { DracoCorners, DracoOrder, DracoSeams } from "./dracoConnectivity/corners";
export { dracoByDegree, dracoDepthFirst } from "./dracoConnectivity/walk";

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
		const active: int32[] = [];
		const splitActive: Map<int32, int32> = new Map<int32, int32>();
		const merged: int32[] = [];
		for (let index: int32 = 0; index < symbols; index++) {
			const corner = 3 * index;
			const symbol = traversal.symbol();
			const placed = match (symbol) {
				TOPOLOGY_E => this.startPart(corner, active),
				TOPOLOGY_C => this.closeVertex(corner, active),
				TOPOLOGY_R | TOPOLOGY_L => this.addVertex(corner, active, symbol == TOPOLOGY_R),
				TOPOLOGY_S => this.joinParts(
					corner, active, splitActive.get(index), traversal, compact ? merged : null,
				),
				_ => false,
			};
			if (!placed) { return NONE; }
			const top = active[active.length - 1];
			traversal.reached(this.table, top);
			const mayInterrupt = symbol != TOPOLOGY_C && symbol != TOPOLOGY_S;
			if (mayInterrupt && !this.resume(symbols, index, top, splitActive)) { return NONE; }
		}
		if (!this.close(traversal, active, symbols)) { return NONE; }
		return this.fillGaps(merged);
	}

	// TOPOLOGY_E: a triangle of three new vertices.
	private startPart(corner: int32, active: int32[]): boolean {
		const vertexOf = this.table.vertexOf;
		const leftMost = this.table.leftMost;
		if ((leftMost.length as int32) + 3 > (this.onHole.length as int32)) { return false; }
		for (let i: int32 = 0; i < 3; i++) {
			vertexOf[corner + i] = leftMost.length as int32;
			leftMost.push(corner + i);
		}
		active.push(corner);
		return true;
	}

	// TOPOLOGY_C: the triangle that closes the fan around the vertex after the active corner.
	private closeVertex(corner: int32, active: int32[]): boolean {
		if (active.length == 0) { return false; }
		const table = this.table;
		const vertexOf = table.vertexOf;
		const a = active[active.length - 1];
		const middle = table.vertex(after(a));
		const b = after(table.left(middle));
		if (!this.open2(a, b)) { return false; }
		const beforeA = table.vertex(before(a));
		const afterB = table.vertex(after(b));
		if (middle == beforeA || middle == afterB) { return false; }
		this.join(a, corner + 1);
		this.join(b, corner + 2);
		vertexOf[corner] = middle;
		vertexOf[corner + 1] = afterB;
		vertexOf[corner + 2] = beforeA;
		table.leftMost[beforeA] = corner + 2;
		this.onHole[middle] = false;
		active[active.length - 1] = corner;
		return true;
	}

	// TOPOLOGY_R and TOPOLOGY_L: a triangle of one new vertex, on the right or the left.
	private addVertex(corner: int32, active: int32[], right: boolean): boolean {
		if (active.length == 0) { return false; }
		const table = this.table;
		const vertexOf = table.vertexOf;
		const leftMost = table.leftMost;
		const a = active[active.length - 1];
		if (table.oppositeOf[a] >= 0 ||
			(leftMost.length as int32) + 1 > (this.onHole.length as int32)) {
			return false;
		}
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
		return true;
	}

	// TOPOLOGY_S: the triangle that joins the active part to the one before it, or to `resumed`; the
	// vertex the two shared is one again and goes to `merged`.
	private joinParts(
		corner: int32, active: int32[], resumed: int32 | null, traversal: Traversal,
		merged: int32[] | null,
	): boolean {
		if (active.length == 0) { return false; }
		const table = this.table;
		const vertexOf = table.vertexOf;
		const leftMost = table.leftMost;
		const b = active[active.length - 1];
		active.pop();
		if (resumed !== null) { active.push(resumed); }
		if (active.length == 0) { return false; }
		const a = active[active.length - 1];
		if (!this.open2(a, b)) { return false; }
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
			if (moved == first) { return false; }
		}
		leftMost[gone] = NONE;
		if (merged !== null) { merged.push(gone); }
		active[active.length - 1] = corner;
		return true;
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
