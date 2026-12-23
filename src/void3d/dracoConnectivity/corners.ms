// Draco's corner tables (dracoConnectivity.ms): mesh/corner_table.h and
// mesh/mesh_attribute_corner_table.cc of google/draco d6c1acf.
// Copyright 2016 The Draco Authors, Apache License 2.0: draco-LICENSE.txt.

export const NONE: int32 = -1;

export function filled(count: int32, value: int32): int32[] {
	const out: int32[] = new Array(count);
	for (let i: int32 = 0; i < count; i++) { out[i] = value; }
	return out;
}

export function flags(count: int32): boolean[] {
	const out: boolean[] = new Array(count);
	for (let i: int32 = 0; i < count; i++) { out[i] = false; }
	return out;
}

@inline export function after(corner: int32): int32 {
	if (corner < 0) { return NONE; }
	return corner % 3 == 2 ? corner - 2 : corner + 1;
}

@inline export function before(corner: int32): int32 {
	if (corner < 0) { return NONE; }
	return corner % 3 == 0 ? corner + 2 : corner - 1;
}

// A corner is a triangle's index times three and one of its three places; a corner's opposite is
// the one across the edge it faces. An attribute with seams has a table of its own, whose edges on
// a seam have no opposite (MeshAttributeCornerTable).
export class DracoCorners {
	vertexOf: int32[];
	oppositeOf: int32[];
	// A corner of each vertex from which SwingRight reaches the others.
	leftMost: int32[] = [];

	constructor(corners: int32) {
		this.vertexOf = filled(corners, NONE);
		this.oppositeOf = filled(corners, NONE);
	}

	@inline
	next(corner: int32): int32 { return after(corner); }

	@inline
	previous(corner: int32): int32 { return before(corner); }

	@inline
	opposite(corner: int32): int32 { return corner < 0 ? NONE : this.oppositeOf[corner]; }

	@inline
	vertex(corner: int32): int32 { return corner < 0 ? NONE : this.vertexOf[corner]; }

	@inline
	left(vertex: int32): int32 { return vertex < 0 ? NONE : this.leftMost[vertex]; }

	@inline
	swingLeft(corner: int32): int32 { return after(this.opposite(after(corner))); }

	@inline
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
