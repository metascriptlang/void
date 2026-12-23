// The order in which Draco visits a mesh's vertices (dracoConnectivity.ms):
// compression/mesh/traverser/ of google/draco d6c1acf.
// Copyright 2016 The Draco Authors, Apache License 2.0: draco-LICENSE.txt.

import { DracoCorners, DracoOrder, after, before, filled, flags } from "./corners";

// What both traversers share (TraverserBase): what was seen, and what a new vertex adds to the
// order.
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
