// Draco's edgebreaker symbols (dracoConnectivity.ms): the standard and valence traversals of
// compression/mesh/ of google/draco d6c1acf.
// Copyright 2016 The Draco Authors, Apache License 2.0: draco-LICENSE.txt.

import { DracoBits, DracoFlags, DracoReader, dracoSymbols } from "../dracoEntropy";
import { DracoCorners, NONE, after, before, filled } from "./corners";

export const BROKEN = "its triangles are broken";

// EdgebreakerTopologyBitPattern.
export const TOPOLOGY_C: int32 = 0;
export const TOPOLOGY_S: int32 = 1;
export const TOPOLOGY_L: int32 = 3;
export const TOPOLOGY_R: int32 = 5;
export const TOPOLOGY_E: int32 = 7;
const TOPOLOGY_INVALID: int32 = 9;
const BY_SYMBOL: readonly int32[] = [TOPOLOGY_C, TOPOLOGY_S, TOPOLOGY_L, TOPOLOGY_R, TOPOLOGY_E];

const VALENCE_LEAST: int32 = 2;
const VALENCE_MOST: int32 = 7;

// MeshEdgebreakerTraversalDecoder, and with contexts MeshEdgebreakerTraversalValenceDecoder.
export class Traversal {
	private bits: DracoBits | null = null;
	private starts: DracoFlags;
	private seams: DracoFlags[] = [];
	private contexts: uint32[][] = [];
	private valences: int32[] = [];
	private context: int32 = NONE;
	private last: int32 = TOPOLOGY_E;

	constructor(reader: DracoReader) { this.starts = new DracoFlags(reader); }

	open(
		reader: DracoReader, byValence: boolean, faces: int32, vertices: int32, seamed: int32,
	): boolean {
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

	// NewActiveCornerReached: the valence of the vertex after the active corner foretells the next
	// symbol.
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
		this.context =
			Math.min(VALENCE_MOST, Math.max(VALENCE_LEAST, this.valences[next])) - VALENCE_LEAST;
	}

	merge(into: int32, from: int32): void {
		if (this.bits === null) { this.valences[into] += this.valences[from]; }
	}

	startsInside(): boolean { return this.starts.next(); }

	seam(index: int32): boolean { return this.seams[index].next(); }
}
