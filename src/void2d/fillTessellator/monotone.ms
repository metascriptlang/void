import { Vec2, vec2 } from "../types";
import { fmax, fmin, isAfter } from "./geometry";

export enum Side {
	Left,
	Right,
}

// ===== monotone polygons (monotone.rs) =====

struct MonotoneVertex {
	pos: Vec2;
	id: int32;
	side: Side;
}

function cross(ax: float32, ay: float32, bx: float32, by: float32): float32 {
	return ax * by - ay * bx;
}

class BasicMonotoneTessellator {
	stack: MonotoneVertex[] = [];
	previous: MonotoneVertex = { pos: vec2(0.0, 0.0), id: 0, side: Side.Left };
	triangles: int32[] = [];

	begin(pos: Vec2, id: int32): void {
		const first: MonotoneVertex = { pos: pos, id: id, side: Side.Left };
		this.previous = first;
		this.triangles = [];
		this.stack = [first];
	}

	monotoneVertex(current: MonotoneVertex): void {
		if (current.side != this.previous.side) {
			const count: int32 = this.stack.length as int32;
			for (let i: int32 = 0; i < count - 1; i++) {
				let a: MonotoneVertex = this.stack[i];
				let b: MonotoneVertex = this.stack[i + 1];
				const winding: boolean = cross(
					a.pos.x - b.pos.x, a.pos.y - b.pos.y,
					current.pos.x - b.pos.x, current.pos.y - b.pos.y,
				) >= 0.0;
				if (!winding) {
					const swap: MonotoneVertex = a;
					a = b;
					b = swap;
				}
				this.pushTriangle(a.id, b.id, current.id);
			}
			this.stack = [this.previous];
		} else {
			let lastPopped: MonotoneVertex = this.stack.pop();
			while ((this.stack.length as int32) > 0) {
				let a: MonotoneVertex = lastPopped;
				let b: MonotoneVertex = this.stack[(this.stack.length as int32) - 1];
				if (current.side == Side.Right) {
					const swap: MonotoneVertex = a;
					a = b;
					b = swap;
				}
				const turn: float32 = cross(
					current.pos.x - b.pos.x, current.pos.y - b.pos.y,
					a.pos.x - b.pos.x, a.pos.y - b.pos.y,
				);
				if (turn >= 0.0) {
					this.pushTriangle(b.id, a.id, current.id);
					lastPopped = this.stack.pop();
				} else {
					break;
				}
			}
			this.stack.push(lastPopped);
		}
		this.stack.push(current);
		this.previous = current;
	}

	end(pos: Vec2, id: int32): void {
		const side: Side = this.previous.side == Side.Left ? Side.Right : Side.Left;
		this.monotoneVertex({ pos: pos, id: id, side: side });
		this.stack = [];
	}

	pushTriangle(a: int32, b: int32, c: int32): void {
		this.triangles.push(a);
		this.triangles.push(b);
		this.triangles.push(c);
	}

	flush(output: int32[]): void {
		for (const index of this.triangles) { output.push(index); }
		this.triangles = [];
	}
}

class SideEvents {
	referencePoint: Vec2 = vec2(0.0, 0.0);
	conservativeReferenceX: float32 = 0.0;
	events: int32[] = [];
	prev: Vec2 = vec2(0.0, 0.0);
	last: MonotoneVertex = { pos: vec2(0.0, 0.0), id: 0, side: Side.Left };

	push(vertex: MonotoneVertex): void {
		this.events.push(vertex.id);
		this.prev = this.last.pos;
		this.last = vertex;
	}
}

function flushSide(side: SideEvents, s: Side, tess: BasicMonotoneTessellator): boolean {
	const len: int32 = side.events.length as int32;
	if (len < 2) { return false; }
	let step: int32 = 1;
	while (step * 2 < len) {
		let lastIndex: int32 = 0;
		const imax: int32 = (len - 1) / (2 * step);
		for (let i: int32 = 0; i < imax; i++) {
			let a: int32 = i * 2 * step;
			let b: int32 = a + step;
			lastIndex = b + step;
			if (s == Side.Right) {
				const swap: int32 = a;
				a = b;
				b = swap;
			}
			tess.pushTriangle(side.events[a], side.events[b], side.events[lastIndex]);
		}
		if (lastIndex + step < len) {
			let b: int32 = lastIndex;
			let c: int32 = lastIndex + step;
			if (s == Side.Right) {
				const swap: int32 = b;
				b = c;
				c = swap;
			}
			tess.pushTriangle(side.events[0], side.events[b], side.events[c]);
		}
		step = step * 2;
	}
	side.events = [];
	side.push(side.last);
	side.referencePoint = side.last.pos;
	return true;
}

export class MonotoneTessellator {
	tess: BasicMonotoneTessellator = new BasicMonotoneTessellator();
	left: SideEvents = new SideEvents();
	right: SideEvents = new SideEvents();

	begin(pos: Vec2, id: int32): void {
		this.tess.begin(pos, id);
		this.left.referencePoint = pos;
		this.left.conservativeReferenceX = pos.x;
		this.right.referencePoint = pos;
		this.right.conservativeReferenceX = pos.x;
		this.left.prev = pos;
		this.right.prev = pos;
		this.left.events = [];
		this.right.events = [];
		this.left.push({ pos: pos, id: id, side: Side.Left });
		this.right.push({ pos: pos, id: id, side: Side.Right });
	}

	vertex(pos: Vec2, id: int32, side: Side): void {
		if (side == Side.Left) {
			this.left.referencePoint = vec2(fmax(this.left.referencePoint.x, pos.x),
				this.left.referencePoint.y);
			this.left.conservativeReferenceX =
				fmax(this.left.conservativeReferenceX, this.left.referencePoint.x);
		} else {
			this.right.referencePoint = vec2(fmin(this.right.referencePoint.x, pos.x),
				this.right.referencePoint.y);
			this.right.conservativeReferenceX =
				fmin(this.right.conservativeReferenceX, this.right.referencePoint.x);
		}
		const dx: float32 = this.right.conservativeReferenceX - this.left.conservativeReferenceX;
		const sideEvents: SideEvents = side == Side.Left ? this.left : this.right;
		const opposite: SideEvents = side == Side.Left ? this.right : this.left;
		const dy: float32 = pos.y - sideEvents.referencePoint.y;
		const sidesAreClose: boolean = dx < dy * 0.1;
		let outwardTurn: boolean = false;
		if (!sidesAreClose && (sideEvents.events.length as int32) >= 2) {
			const sign: float32 = side == Side.Left ? 1.0 : -1.0;
			const prev: Vec2 = sideEvents.prev;
			const last: Vec2 = sideEvents.last.pos;
			outwardTurn =
				cross(prev.x - last.x, prev.y - last.y, pos.x - last.x, pos.y - last.y) * sign <
					0.0;
		}
		if (outwardTurn || sidesAreClose) {
			if (isAfter(sideEvents.last.pos, opposite.last.pos)) {
				const otherSide: Side = side == Side.Left ? Side.Right : Side.Left;
				if (flushSide(opposite, otherSide, this.tess)) {
					this.tess.monotoneVertex(opposite.last);
					sideEvents.conservativeReferenceX = sideEvents.referencePoint.x;
				}
			}
			if (flushSide(sideEvents, side, this.tess)) {
				this.tess.monotoneVertex(sideEvents.last);
				opposite.conservativeReferenceX = opposite.referencePoint.x;
			}
		}
		sideEvents.push({ pos: pos, id: id, side: side });
	}

	end(pos: Vec2, id: int32): void {
		const a: boolean = flushSide(this.left, Side.Left, this.tess);
		const b: boolean = flushSide(this.right, Side.Right, this.tess);
		if (a && b) {
			let v1: MonotoneVertex = this.left.last;
			let v2: MonotoneVertex = this.right.last;
			if (isAfter(v1.pos, v2.pos)) {
				const swap: MonotoneVertex = v1;
				v1 = v2;
				v2 = swap;
			}
			this.tess.monotoneVertex(v1);
			this.tess.monotoneVertex(v2);
		} else if (a) {
			this.tess.monotoneVertex(this.left.last);
		} else if (b) {
			this.tess.monotoneVertex(this.right.last);
		}
		this.tess.end(pos, id);
	}
}
