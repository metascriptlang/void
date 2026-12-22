// The buffer codecs of EXT_meshopt_compression and KHR_meshopt_compression, for an app that opens
// such glTF files, as gltfpack and Blender write them:
//
//     useMeshopt();                       // once, before the first load
//
// meshoptimizer's scalar decoders (zeux/meshoptimizer 67a14bf, src/vertexcodec.cpp, indexcodec.cpp,
// vertexfilter.cpp), with its checks against malformed data.
// Copyright (c) 2016-2026 Arseny Kapoulkine, MIT licence: meshoptimizer-LICENSE.md.

import { MeshoptError, MeshoptFilter, MeshoptMode, decodeMeshoptWith } from "./gltfPackedView";

export function useMeshopt(): void { decodeMeshoptWith(decodeMeshopt, "gltfWorker.ms -d:voidGltfMeshopt"); }

const VERTEX_HEADER: int32 = 0xa0;
const INDEX_HEADER: int32 = 0xe0;
const SEQUENCE_HEADER: int32 = 0xd0;
const VERTEX_BLOCK_BYTES: int32 = 8192;
const VERTEX_BLOCK_MAX: int32 = 256;
const GROUP: int32 = 16;
const GROUP_DECODE_LIMIT: int32 = 24;
const TAIL_MIN_V0: int32 = 32;
const TAIL_MIN_V1: int32 = 24;
const INDEX_TAIL: int32 = 16;
const SEQUENCE_TAIL: int32 = 4;

// decodeBytesGroup: 16 deltas into `out`; answers where the next group starts. The caller has
// checked that the 24 bytes the longest group takes are there.
function decodeGroup(data: Readonly<Span<uint8>>, from: int32, out: Span<uint8>, bits: int32): int32 {
	if (bits == 0) {
		for (let i: int32 = 0; i < GROUP; i++) { out[i] = 0; }
		return from;
	}
	if (bits == 8) {
		const raw: Readonly<Span<uint8>> = data[from..from + GROUP];
		for (let i: int32 = 0; i < GROUP; i++) { out[i] = raw[i]; }
		return from + GROUP;
	}
	const sentinel: int32 = (1 << bits) - 1;
	const perByte: int32 = 8 / bits;
	let rest: int32 = from + bits * 2;
	let at: int32 = 0;
	for (let i: int32 = 0; i < bits * 2; i++) {
		const packed = data[from + i] as int32;
		for (let k: int32 = 0; k < perByte; k++) {
			const shift: int32 = bits == 1 ? k : 8 - bits - k * bits;
			let value: int32 = (packed >> shift) & sentinel;
			if (value == sentinel) {
				value = data[rest] as int32;
				rest++;
			}
			out[at] = value as uint8;
			at++;
		}
	}
	return rest;
}

// kBitsV0 {0, 2, 4, 8}, and kBitsV1 {0, 1, 2, 4, 8} from the column's control (0 or 1).
const V0_BITS: int32 = -1;

function groupBits(control: int32, mode: int32): int32 {
	const at: int32 = control == V0_BITS ? (mode == 0 ? 0 : mode + 1) : control + mode;
	return at == 0 ? 0 : 1 << (at - 1);
}

// decodeBytes: answers where the data after it starts, or -1 when it is short.
function decodeBytes(
	data: Readonly<Span<uint8>>, from: int32, out: Span<uint8>, count: int32,
	control: int32,
): int32 {
	const groups: int32 = count / GROUP;
	const headerBytes: int32 = (groups + 3) / 4;
	if (data.length - from < headerBytes) { return -1; }
	let at: int32 = from + headerBytes;
	for (let i: int32 = 0; i < groups; i++) {
		if (data.length - at < GROUP_DECODE_LIMIT) { return -1; }
		const mode: int32 = ((data[from + i / 4] as int32) >> ((i % 4) * 2)) & 3;
		at = decodeGroup(data, at, out[i * GROUP..(i + 1) * GROUP], groupBits(control, mode));
	}
	return at;
}

function decodeDeltas8(
	deltas: Readonly<Span<uint8>>, target: Span<uint8>, at: int32, count: int32, stride: int32,
	last: Readonly<Span<uint8>>,
): void {
	for (let k: int32 = 0; k < 4; k++) {
		const column: Readonly<Span<uint8>> = deltas[k * count..(k + 1) * count];
		let previous = last[k] as int32;
		let offset: int32 = at + k;
		for (let i: int32 = 0; i < count; i++) {
			const v = column[i] as int32;
			previous = (((v >> 1) ^ -(v & 1)) + previous) & 255;
			target[offset] = previous as uint8;
			offset += stride;
		}
	}
}

function decodeDeltas16(
	deltas: Readonly<Span<uint8>>, target: Span<uint8>, at: int32, count: int32, stride: int32,
	last: Readonly<Span<uint8>>,
): void {
	for (let k: int32 = 0; k < 4; k += 2) {
		const low: Readonly<Span<uint8>> = deltas[k * count..(k + 1) * count];
		const high: Readonly<Span<uint8>> = deltas[(k + 1) * count..(k + 2) * count];
		let previous: int32 = (last[k] as int32) | ((last[k + 1] as int32) << 8);
		let offset: int32 = at + k;
		for (let i: int32 = 0; i < count; i++) {
			const v: int32 = (low[i] as int32) | ((high[i] as int32) << 8);
			previous = (((v >> 1) ^ -(v & 1)) + previous) & 65535;
			target[offset] = (previous & 255) as uint8;
			target[offset + 1] = (previous >> 8) as uint8;
			offset += stride;
		}
	}
}

function decodeXor32(
	deltas: Readonly<Span<uint8>>, target: Span<uint8>, at: int32, count: int32, stride: int32,
	last: Readonly<Span<uint8>>, rotation: uint32,
): void {
	const back: uint32 = (32 - rotation) & 31;
	let previous: uint32 = uint32At(last, 0);
	let offset: int32 = at;
	for (let i: int32 = 0; i < count; i++) {
		const v: uint32 = (deltas[i] as uint32) | ((deltas[i + count] as uint32) << 8)
			| ((deltas[i + count * 2] as uint32) << 16) | ((deltas[i + count * 3] as uint32) << 24);
		previous = ((v << rotation) | (v >> back)) ^ previous;
		putUint32(target, offset, previous);
		offset += stride;
	}
}

function uint32At(bytes: Readonly<Span<uint8>>, at: int32): uint32 {
	return (bytes[at] as uint32) | ((bytes[at + 1] as uint32) << 8)
		| ((bytes[at + 2] as uint32) << 16) | ((bytes[at + 3] as uint32) << 24);
}

function putUint32(bytes: Span<uint8>, at: int32, value: uint32): void {
	bytes[at] = (value & 255) as uint8;
	bytes[at + 1] = ((value >> 8) & 255) as uint8;
	bytes[at + 2] = ((value >> 16) & 255) as uint8;
	bytes[at + 3] = (value >> 24) as uint8;
}

function decodeVertices(
	source: Readonly<Span<uint8>>, target: Span<uint8>, count: int32, stride: int32,
): Result<void, MeshoptError> {
	if (source.length < 1) { return Result.err(MeshoptError.Truncated); }
	const version: int32 = (source[0] as int32) - VERTEX_HEADER;
	if (version != 0 && version != 1) { return Result.err(MeshoptError.Header); }
	const channelBytes: int32 = version == 0 ? 0 : stride / 4;
	const tail: int32 = stride + channelBytes;
	const paddedTail: int32 = Math.max(tail, version == 0 ? TAIL_MIN_V0 : TAIL_MIN_V1);
	if (source.length - 1 < paddedTail) { return Result.err(MeshoptError.Truncated); }
	const tailAt: int32 = source.length - tail;
	let last: Vec<uint8> = new Array(stride);
	for (let i: int32 = 0; i < stride; i++) { last[i] = source[tailAt + i]; }
	const channels: Readonly<Span<uint8>> = source[tailAt + stride..source.length];
	const blockMax: int32 = Math.min((VERTEX_BLOCK_BYTES / stride) & ~(GROUP - 1), VERTEX_BLOCK_MAX);
	let deltas: Vec<uint8> = new Array(VERTEX_BLOCK_MAX * 4 + GROUP);
	let at: int32 = 1;
	let first: int32 = 0;
	while (first < count) {
		const block: int32 = Math.min(count - first, blockMax);
		const aligned: int32 = (block + GROUP - 1) & ~(GROUP - 1);
		const control: int32 = at;
		if (source.length - at < channelBytes) { return Result.err(MeshoptError.Truncated); }
		at += channelBytes;
		for (let k: int32 = 0; k < stride; k += 4) {
			const controls: int32 = version == 0 ? 0 : source[control + k / 4] as int32;
			for (let j: int32 = 0; j < 4; j++) {
				const mode: int32 = (controls >> (j * 2)) & 3;
				const column: Span<uint8> = deltas[j * block..j * block + aligned];
				if (mode == 3) {
					if (source.length - at < block) { return Result.err(MeshoptError.Truncated); }
					const raw: Readonly<Span<uint8>> = source[at..at + block];
					for (let i: int32 = 0; i < block; i++) { column[i] = raw[i]; }
					at += block;
				} else if (mode == 2) {
					for (let i: int32 = 0; i < block; i++) { column[i] = 0; }
				} else {
					at = decodeBytes(source, at, column, aligned, version == 0 ? V0_BITS : mode);
					if (at < 0) { return Result.err(MeshoptError.Truncated); }
				}
			}
			const channel: int32 = version == 0 ? 0 : channels[k / 4] as int32;
			const previous: Readonly<Span<uint8>> = last[k..k + 4];
			const origin: int32 = first * stride + k;
			const kind: int32 = channel & 3;
			if (kind == 0) { decodeDeltas8(deltas, target, origin, block, stride, previous); }
			else if (kind == 1) { decodeDeltas16(deltas, target, origin, block, stride, previous); }
			else if (kind == 2) {
				decodeXor32(deltas, target, origin, block, stride, previous,
					((32 - (channel >> 4)) & 31) as uint32);
			} else { return Result.err(MeshoptError.Channel); }
		}
		first += block;
		for (let i: int32 = 0; i < stride; i++) { last[i] = target[(first - 1) * stride + i]; }
	}
	if (source.length - at != paddedTail) { return Result.err(MeshoptError.Trailing); }
	return Result.ok(null);
}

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

function decodeTriangles(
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

function decodeSequence(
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

function signedAt(bytes: Readonly<Span<uint8>>, at: int32, size: int32): int32 {
	if (size == 1) {
		const v = bytes[at] as int32;
		return v >= 128 ? v - 256 : v;
	}
	const v: int32 = (bytes[at] as int32) | ((bytes[at + 1] as int32) << 8);
	return v >= 32768 ? v - 65536 : v;
}

function putComponent(bytes: Span<uint8>, at: int32, size: int32, value: int32): void {
	bytes[at] = (value & 255) as uint8;
	if (size == 2) { bytes[at + 1] = ((value >> 8) & 255) as uint8; }
}

// The C's int(v + 0.5) away from zero. A value a hostile file drove out of range or to NaN
// becomes 0, because the filters' own checks do not cover it.
function rounded(v: float32): int32 {
	if (!(v > -65537.0 && v < 65537.0)) { return 0; }
	return (v + (v >= 0.0 ? 0.5 : -0.5)) as int32;
}

function filterOctahedral(data: Span<uint8>, count: int32, stride: int32): void {
	const size: int32 = stride / 4;
	const max: float32 = size == 1 ? 127.0 : 32767.0;
	for (let i: int32 = 0; i < count; i++) {
		const at: int32 = i * stride;
		let x = signedAt(data, at, size) as float32;
		let y = signedAt(data, at + size, size) as float32;
		const one = signedAt(data, at + size * 2, size) as float32;
		const z: float32 = one - (x >= 0.0 ? x : -x) - (y >= 0.0 ? y : -y);
		const t: float32 = z >= 0.0 ? 0.0 : z;
		x += x >= 0.0 ? t : -t;
		y += y >= 0.0 ? t : -t;
		const s: float32 = max / (Math.sqrt(x * x + y * y + z * z) as float32);
		putComponent(data, at, size, rounded(x * s));
		putComponent(data, at + size, size, rounded(y * s));
		putComponent(data, at + size * 2, size, rounded(z * s));
	}
}

function filterQuaternion(data: Span<uint8>, count: int32): void {
	const scale: float32 = 23169.767;
	for (let i: int32 = 0; i < count; i++) {
		const at: int32 = i * 8;
		const packed: int32 = signedAt(data, at + 6, 2);
		const s = (packed | 3) as float32;
		const x = signedAt(data, at, 2) as float32;
		const y = signedAt(data, at + 2, 2) as float32;
		const z = signedAt(data, at + 4, 2) as float32;
		const ww: float32 = s * s * 2.0 - x * x - y * y - z * z;
		const w: float32 = Math.sqrt(ww >= 0.0 ? ww : 0.0) as float32;
		const ss: float32 = scale / s;
		const largest: int32 = packed & 3;
		putComponent(data, at + ((largest + 1) & 3) * 2, 2, rounded(x * ss));
		putComponent(data, at + ((largest + 2) & 3) * 2, 2, rounded(y * ss));
		putComponent(data, at + ((largest + 3) & 3) * 2, 2, rounded(z * ss));
		putComponent(data, at + largest * 2, 2, rounded(w * ss));
	}
}

// ldexp(mantissa, exponent) as float32 bits: exact, since the mantissa has 24 bits. An exponent
// outside the format's -100..100 that leaves the normal range becomes 0 or infinity.
function exponentialBits(v: uint32): uint32 {
	const negative: boolean = (v & 0x800000) != 0;
	let mantissa: uint32 = v & 0xffffff;
	if (negative) { mantissa = 0x1000000 - mantissa; }
	if (mantissa == 0) { return 0; }
	let exponent: int32 = (v >> 24) as int32;
	if (exponent >= 128) { exponent -= 256; }
	exponent += 150;
	while (mantissa < 0x800000) {
		mantissa = mantissa << 1;
		exponent--;
	}
	const sign: uint32 = negative ? 0x80000000 : 0;
	if (mantissa >= 0x1000000) { mantissa = mantissa >> 1; exponent++; }
	if (exponent <= 0) { return sign; }
	if (exponent >= 255) { return sign | 0x7f800000; }
	return sign | ((exponent as uint32) << 23) | (mantissa & 0x7fffff);
}

function filterExponential(data: Span<uint8>, count: int32, stride: int32): void {
	for (let at: int32 = 0; at < count * stride; at += 4) {
		putUint32(data, at, exponentialBits(uint32At(data, at)));
	}
}

function filterColor(data: Span<uint8>, count: int32, stride: int32): void {
	const size: int32 = stride / 4;
	const mask: int32 = size == 1 ? 255 : 65535;
	for (let i: int32 = 0; i < count; i++) {
		const at: int32 = i * stride;
		const packed: int32 = signedAt(data, at + size * 3, size) & mask;
		let full: int32 = packed | (packed >> 1);
		full |= full >> 2;
		full |= full >> 4;
		full |= full >> 8;
		const y: int32 = signedAt(data, at, size) & mask;
		const co: int32 = signedAt(data, at + size, size);
		const cg: int32 = signedAt(data, at + size * 2, size);
		const alpha: int32 = ((packed << 1) & full) | (packed & 1);
		const s: float32 = (mask as float32) / (full as float32);
		putComponent(data, at, size, rounded(((y + co - cg) as float32) * s));
		putComponent(data, at + size, size, rounded(((y + cg) as float32) * s));
		putComponent(data, at + size * 2, size, rounded(((y - co - cg) as float32) * s));
		putComponent(data, at + size * 3, size, rounded((alpha as float32) * s));
	}
}

// Decodes `count` elements of `stride` bytes into `target`, which holds exactly them. The caller
// has checked the stride and count against the mode and filter.
export function decodeMeshopt(
	source: Readonly<Span<uint8>>, target: Span<uint8>, count: int32, stride: int32,
	mode: MeshoptMode, filter: MeshoptFilter,
): Result<void, MeshoptError> {
	const decoded: Result<void, MeshoptError> = match (mode) {
		MeshoptMode.Attributes => decodeVertices(source, target, count, stride),
		MeshoptMode.Triangles => decodeTriangles(source, target, count, stride),
		MeshoptMode.Indices => decodeSequence(source, target, count, stride),
	};
	if (!decoded.ok) { return decoded; }
	if (filter == MeshoptFilter.Octahedral) { filterOctahedral(target, count, stride); }
	else if (filter == MeshoptFilter.Quaternion) { filterQuaternion(target, count); }
	else if (filter == MeshoptFilter.Exponential) { filterExponential(target, count, stride); }
	else if (filter == MeshoptFilter.Color) { filterColor(target, count, stride); }
	return Result.ok(null);
}
