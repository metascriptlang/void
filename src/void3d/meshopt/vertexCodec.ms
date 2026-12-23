// meshoptimizer 67a14bf, src/vertexcodec.cpp (../meshopt.ms).
// Copyright (c) 2016-2026 Arseny Kapoulkine, MIT licence: meshoptimizer-LICENSE.md.

import { MeshoptError } from "../gltfPackedView";
import { putUint32, uint32At } from "./bytes";

const VERTEX_HEADER: int32 = 0xa0;
const VERTEX_BLOCK_BYTES: int32 = 8192;
const VERTEX_BLOCK_MAX: int32 = 256;
const GROUP: int32 = 16;
const GROUP_DECODE_LIMIT: int32 = 24;
const TAIL_MIN_V0: int32 = 32;
const TAIL_MIN_V1: int32 = 24;

// decodeBytesGroup: 16 deltas into `out`; answers where the next group starts. The caller has
// checked that the 24 bytes the longest group takes are there.
function decodeGroup(
	data: Readonly<Span<uint8>>, from: int32, out: Span<uint8>, bits: int32,
): int32 {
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

export function decodeVertices(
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
	const blockMax: int32 =
		Math.min((VERTEX_BLOCK_BYTES / stride) & ~(GROUP - 1), VERTEX_BLOCK_MAX);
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
