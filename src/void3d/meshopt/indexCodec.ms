// meshoptimizer 67a14bf, src/indexcodec.cpp (../meshopt.ms).
// Copyright (c) 2016-2026 Arseny Kapoulkine, MIT licence: meshoptimizer-LICENSE.md.

import { MeshoptError } from "../gltfPackedView";
import { putUint32 } from "./bytes";

const INDEX_HEADER: int32 = 0xe0;
const SEQUENCE_HEADER: int32 = 0xd0;
const INDEX_TAIL: int32 = 16;
const SEQUENCE_TAIL: int32 = 4;

struct IndexReader {
	at: int32;
	last: uint32;
}

// decodeVByte: at most five bytes, so malformed data ends too.
function readVarint(source: Readonly<Span<uint8>>, ref reader: IndexReader): uint32 {
	const lead = source[reader.at] as uint32;
	reader.at++;
	if (lead < 128) { return lead; }
	let value: uint32 = lead & 127;
	for (let shift: uint32 = 7; shift <= 28; shift += 7) {
		const group = source[reader.at] as uint32;
		reader.at++;
		value |= (group & 127) << shift;
		if (group < 128) { break; }
	}
	return value;
}

function unzigzag(v: uint32): uint32 {
	return (v & 1) != 0 ? ~(v >> 1) : v >> 1;
}

function readIndex(source: Readonly<Span<uint8>>, ref reader: IndexReader): uint32 {
	reader.last = reader.last + unzigzag(readVarint(source, reader));
	return reader.last;
}

function putIndex(target: Span<uint8>, at: int32, stride: int32, value: uint32): void {
	if (stride == 4) {
		putUint32(target, at * 4, value);
		return;
	}
	target[at * 2] = (value & 255) as uint8;
	target[at * 2 + 1] = ((value >> 8) & 255) as uint8;
}

struct TriangleFifo {
	edges: Vec<uint32>;
	edgeAt: int32;
	vertices: Vec<uint32>;
	vertexAt: int32;
}

function pushEdge(ref fifo: TriangleFifo, a: uint32, b: uint32): void {
	fifo.edges[fifo.edgeAt * 2] = a;
	fifo.edges[fifo.edgeAt * 2 + 1] = b;
	fifo.edgeAt = (fifo.edgeAt + 1) & 15;
}

function pushVertex(ref fifo: TriangleFifo, v: uint32): void {
	fifo.vertices[fifo.vertexAt] = v;
	fifo.vertexAt = (fifo.vertexAt + 1) & 15;
}

function recentVertex(fifo: Readonly<TriangleFifo>, back: int32): uint32 {
	return fifo.vertices[(fifo.vertexAt - back) & 15];
}

export function decodeTriangles(
	source: Readonly<Span<uint8>>, target: Span<uint8>, count: int32, stride: int32,
): Result<void, MeshoptError> {
	const triangles: int32 = count / 3;
	if (source.length < 1 + triangles + INDEX_TAIL) { return Result.err(MeshoptError.Truncated); }
	const version: int32 = (source[0] as int32) - INDEX_HEADER;
	if (version != 0 && version != 1) { return Result.err(MeshoptError.Header); }
	const fifoCodes: int32 = version == 1 ? 13 : 15;
	const table: int32 = source.length - INDEX_TAIL;
	let fifo: TriangleFifo = {
		edges: new Array(32), edgeAt: 0, vertices: new Array(16), vertexAt: 0,
	};
	for (let i: int32 = 0; i < 32; i++) { fifo.edges[i] = 0xffffffff; }
	for (let i: int32 = 0; i < 16; i++) { fifo.vertices[i] = 0xffffffff; }
	let reader: IndexReader = { at: 1 + triangles, last: 0 };
	let next: uint32 = 0;
	for (let t: int32 = 0; t < triangles; t++) {
		const code = source[1 + t] as int32;
		let a: uint32 = 0;
		let b: uint32 = 0;
		let c: uint32 = 0;
		if (code < 0xf0) {
			const edge: int32 = ((fifo.edgeAt - 1 - (code >> 4)) & 15) * 2;
			a = fifo.edges[edge];
			b = fifo.edges[edge + 1];
			const low: int32 = code & 15;
			if (low == 0) {
				c = next;
				next = next + 1;
				pushVertex(fifo, c);
			} else if (low < fifoCodes) {
				c = recentVertex(fifo, 1 + low);
			} else {
				if (reader.at > table) { return Result.err(MeshoptError.Truncated); }
				if (low == 15) { c = readIndex(source, reader); }
				else {
					c = low == 13 ? reader.last - 1 : reader.last + 1;
					reader.last = c;
				}
				pushVertex(fifo, c);
			}
			pushEdge(fifo, c, b);
			pushEdge(fifo, a, c);
		} else {
			let codes: int32 = 0;
			if (code < 0xfe) { codes = source[table + (code & 15)] as int32; }
			else {
				if (reader.at > table) { return Result.err(MeshoptError.Truncated); }
				codes = source[reader.at] as int32;
				reader.at++;
				if (codes == 0) { next = 0; }
			}
			const freeA: boolean = code == 0xff;
			const high: int32 = codes >> 4;
			const low: int32 = codes & 15;
			const read: boolean = code >= 0xfe;
			if (!freeA) { a = next; next = next + 1; }
			if (high == 0) { b = next; next = next + 1; }
			else { b = recentVertex(fifo, high); }
			if (low == 0) { c = next; next = next + 1; }
			else { c = recentVertex(fifo, low); }
			if (freeA) { a = readIndex(source, reader); }
			if (read && high == 15) { b = readIndex(source, reader); }
			if (read && low == 15) { c = readIndex(source, reader); }
			pushVertex(fifo, a);
			if (high == 0 || (read && high == 15)) { pushVertex(fifo, b); }
			if (low == 0 || (read && low == 15)) { pushVertex(fifo, c); }
			pushEdge(fifo, b, a);
			pushEdge(fifo, c, b);
			pushEdge(fifo, a, c);
		}
		putIndex(target, t * 3, stride, a);
		putIndex(target, t * 3 + 1, stride, b);
		putIndex(target, t * 3 + 2, stride, c);
	}
	if (reader.at != table) { return Result.err(MeshoptError.Trailing); }
	return Result.ok(null);
}

export function decodeSequence(
	source: Readonly<Span<uint8>>, target: Span<uint8>, count: int32, stride: int32,
): Result<void, MeshoptError> {
	if (source.length < 1 + count + SEQUENCE_TAIL) { return Result.err(MeshoptError.Truncated); }
	const version: int32 = (source[0] as int32) - SEQUENCE_HEADER;
	if (version != 0 && version != 1) { return Result.err(MeshoptError.Header); }
	const end: int32 = source.length - SEQUENCE_TAIL;
	let reader: IndexReader = { at: 1, last: 0 };
	let baselines: Vec<uint32> = [0, 0];
	for (let i: int32 = 0; i < count; i++) {
		if (reader.at >= end) { return Result.err(MeshoptError.Truncated); }
		const v: uint32 = readVarint(source, reader);
		const baseline = (v & 1) as int32;
		baselines[baseline] = baselines[baseline] + unzigzag(v >> 1);
		putIndex(target, i, stride, baselines[baseline]);
	}
	if (reader.at != end) { return Result.err(MeshoptError.Trailing); }
	return Result.ok(null);
}
