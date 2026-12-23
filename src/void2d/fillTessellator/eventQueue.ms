import { Vec2, vec2 } from "../types";
import { samePoint, isAfter, comparePositions } from "./geometry";

export const NO_ID: int32 = -1;

// ===== event queue (event_queue.rs) =====

struct TessEvent {
	nextSibling: int32;
	nextEvent: int32;
	position: Vec2;
}

export struct EdgeData {
	to: Vec2;
	rangeStart: float32;
	rangeEnd: float32;
	winding: int32;
	isEdge: boolean;
	fromId: int32;
	toId: int32;
}

export class EventQueue {
	events: TessEvent[] = [];
	edgeData: EdgeData[] = [];
	first: int32 = NO_ID;
	current: Vec2 = vec2(0.0, 0.0);
	prev: Vec2 = vec2(0.0, 0.0);
	second: Vec2 = vec2(0.0, 0.0);
	nth: int32 = 0;
	prevEndpointId: int32 = NO_ID;

	pushUnsorted(position: Vec2): void {
		this.events.push({ nextSibling: NO_ID, nextEvent: NO_ID, position: position });
	}

	insertSorted(position: Vec2, data: EdgeData, after: int32): int32 {
		const idx: int32 = this.events.length as int32;
		this.pushUnsorted(position);
		this.edgeData.push(data);
		this.insertIntoSortedList(idx, position, after);
		return idx;
	}

	insertSibling(sibling: int32, position: Vec2, data: EdgeData): void {
		const idx: int32 = this.events.length as int32;
		this.events.push({
			nextSibling: this.events[sibling].nextSibling, nextEvent: NO_ID, position: position,
		});
		this.edgeData.push(data);
		this.events[sibling].nextSibling = idx;
	}

	vertexEventSorted(position: Vec2, endpointId: int32, after: int32): void {
		const idx: int32 = this.events.length as int32;
		this.pushUnsorted(position);
		this.edgeData.push(vertexData(endpointId));
		this.insertIntoSortedList(idx, position, after);
	}

	insertIntoSortedList(idx: int32, position: Vec2, after: int32): void {
		let prev: int32 = after;
		let current: int32 = after;
		while (current != NO_ID) {
			const pos: Vec2 = this.events[current].position;
			if (samePoint(pos, position)) {
				this.events[idx].nextSibling = this.events[current].nextSibling;
				this.events[current].nextSibling = idx;
				return;
			}
			if (isAfter(pos, position)) {
				this.events[prev].nextEvent = idx;
				this.events[idx].nextEvent = current;
				return;
			}
			prev = current;
			current = this.events[current].nextEvent;
		}
		this.events[prev].nextEvent = idx;
	}

	sort(): void {
		const n: int32 = this.events.length as int32;
		if (n == 0) { return; }
		const keys: int32[] = [];
		for (let i: int32 = 0; i < n; i++) { keys.push(i); }
		keys.sort((a, b) => {
			const order: int32 =
				comparePositions(this.events[a].position, this.events[b].position);
			return order != 0 ? order : a - b;
		});
		this.first = keys[0];
		let groupStart: int32 = 0;
		while (groupStart < n) {
			const head: int32 = keys[groupStart];
			const at: Vec2 = this.events[head].position;
			let prev: int32 = head;
			let i: int32 = groupStart + 1;
			while (i < n && samePoint(this.events[keys[i]].position, at)) {
				this.events[prev].nextSibling = keys[i];
				prev = keys[i];
				i++;
			}
			this.events[prev].nextSibling = NO_ID;
			this.events[head].nextEvent = i < n ? keys[i] : NO_ID;
			groupStart = i;
		}
	}

	vertexEvent(at: Vec2, endpointId: int32): void {
		this.pushUnsorted(at);
		this.edgeData.push(vertexData(endpointId));
	}

	begin(to: Vec2, toId: int32): void {
		this.nth = 0;
		this.current = to;
		this.prevEndpointId = toId;
	}

	end(first: Vec2, firstEndpointId: int32): void {
		if (this.nth == 0) { return; }
		this.lineSegment(first, firstEndpointId);
		if (isAfter(first, this.prev) && isAfter(first, this.second)) {
			this.vertexEvent(first, firstEndpointId);
		}
		this.prevEndpointId = firstEndpointId;
		this.nth = 0;
	}

	addEdge(from: Vec2, to: Vec2, fromId: int32, toId: int32): void {
		if (samePoint(from, to)) { return; }
		let position: Vec2 = from;
		let end: Vec2 = to;
		let t0: float32 = 0.0;
		let t1: float32 = 1.0;
		let winding: int32 = 1;
		if (isAfter(position, to)) {
			end = position;
			position = to;
			t0 = 1.0;
			t1 = 0.0;
			winding = -1;
		}
		this.pushUnsorted(position);
		this.edgeData.push({
			to: end, rangeStart: t0, rangeEnd: t1, winding: winding, isEdge: true,
			fromId: fromId, toId: toId,
		});
		this.nth++;
	}

	lineSegment(to: Vec2, toId: int32): void {
		const from: Vec2 = this.current;
		if (samePoint(from, to)) { return; }
		if (isAfter(from, to) && this.nth > 0 && isAfter(from, this.prev)) {
			this.vertexEvent(from, this.prevEndpointId);
		}
		if (this.nth == 0) { this.second = to; }
		this.addEdge(from, to, this.prevEndpointId, toId);
		this.prev = this.current;
		this.prevEndpointId = toId;
		this.current = to;
	}
}

function vertexData(endpointId: int32): EdgeData {
	return {
		to: vec2(0.0, 0.0), rangeStart: 0.0, rangeEnd: 0.0, winding: 0, isEdge: false,
		fromId: endpointId, toId: endpointId,
	};
}
