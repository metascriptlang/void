// The decoder of KHR_draco_mesh_compression, for an app that opens such glTF files, as Blender and
// glTF-Transform write them:
//
//     useDraco();                         // once, before the first load
//
// A port of google/draco d6c1acf's mesh decoder with the features its glTF build has
// (cmake/draco_options.cmake:194, DRACO_GLTF_BITSTREAM): compression/decode.cc,
// point_cloud/point_cloud_decoder.cc and mesh/mesh_sequential_decoder.cc here, the rest in
// dracoConnectivity.ms, dracoAttributes.ms and dracoEntropy.ms. What C++ leaves to chance on a broken
// file is refused.
// Copyright 2016 The Draco Authors, Apache License 2.0: draco-LICENSE.txt.

import { DracoAttribute, DracoMesh, decodeDracoWith } from "./gltfPackedMesh";
import { DracoReader, dracoSymbols, signedOf } from "./dracoEntropy";
import { DracoCorners, DracoOrder, DracoSeams, DracoTriangles, dracoByDegree, dracoDepthFirst } from "./dracoConnectivity";
import { DRACO_POSITION, DracoPlace, DracoValues } from "./dracoAttributes";

export function useDraco(): void { decodeDracoWith(decodeDraco, "gltfWorker.ms -d:voidGltfDraco"); }

const HEADER = "DRACO";
const TRIANGLES: int32 = 1;
const IN_SEQUENCE: int32 = 0;
const BY_EDGES: int32 = 1;
const HAS_METADATA: uint32 = 0x8000;
const VALENCE: int32 = 2;
// More corners than this for a byte is no mesh an encoder wrote, so nothing is allocated for them.
const CORNERS_PER_BYTE: int64 = 4096;
const MOST_CORNERS: int32 = 268435455;
const MOST_ATTRIBUTES: int32 = 64;
const BROKEN_INDEX = "a triangle names a vertex past the last";

// MetadataDecoder: names and values nobody here asks for, each level's parts after its own.
function skipMetadata(reader: DracoReader): void {
	let levels: int64 = 1;
	const attributes = reader.count();
	for (let i: int32 = 0; i <= attributes && reader.ok(); i++) {
		if (i < attributes) { const _id = reader.count(); }
		levels = 1;
		let named = false;
		while (levels > 0 && reader.ok()) {
			if (named) { reader.skip(reader.byte()); }
			named = true;
			levels--;
			const entries = reader.count();
			for (let j: int32 = 0; j < entries && reader.ok(); j++) {
				reader.skip(reader.byte());
				reader.skip(reader.count());
			}
			levels += reader.count();
		}
	}
}

// MeshSequentialDecoder::DecodeConnectivity: the corners as they are, or as steps from the one before.
function sequentialIndices(reader: DracoReader, corners: int32, points: int32): int32[] {
	const faces = reader.count();
	const counted = reader.count();
	if (reader.ok() && (faces != corners / 3 || counted != points)) {
		reader.fail(`it holds ${faces} triangles of ${counted} vertices and its accessors count ${corners / 3} of ${points}`);
	}
	const indices: int32[] = new Array(corners);
	const packed = reader.byte() == 0;
	if (!reader.ok()) { return indices; }
	const steps: uint32[] = packed ? dracoSymbols(reader, corners, 1) : [];
	const width: int32 = points < 256 ? 1 : (points < 65536 ? 2 : (points < 2097152 ? 0 : 4));
	let last: int64 = 0;
	for (let i: int32 = 0; i < corners && reader.ok(); i++) {
		if (packed) {
			const step = steps[i];
			last += (step & 1) == 0 ? (step >> 1) as int64 : -((step >> 1) as int64);
		} else {
			last = width == 0 ? reader.count() as int64 : reader.word(width) as int64;
		}
		if (last < 0 || last >= points) { reader.fail(BROKEN_INDEX); } else { indices[i] = last as int32; }
	}
	return indices;
}

function inSequence(points: int32): DracoPlace {
	const order = new DracoOrder(0);
	for (let i: int32 = 0; i < points; i++) { order.points.push(i); }
	return { table: null, order: order, valueAt: order.points };
}

// MeshEdgebreakerDecoderImpl::CreateAttributesDecoder: which table a decoder's values follow, and how.
struct DecoderHead {
	table: DracoCorners;
	byDegree: boolean;
}

function decoderHead(reader: DracoReader, triangles: DracoTriangles, seen: int32[]): DecoderHead {
	const own = reader.signedByte();
	const byCorner = reader.byte() != 0;
	const traversal = reader.byte();
	const known = own < (triangles.seams.length as int32) && !seen.includes(own < 0 ? -1 : own) &&
		traversal < 2 && !(byCorner && (own < 0 || traversal != 0));
	if (!known) {
		reader.fail("its attributes follow no known order");
		return { table: triangles.table, byDegree: false };
	}
	seen.push(own < 0 ? -1 : own);
	return { table: byCorner ? triangles.seams[own].table : triangles.table, byDegree: traversal == 1 };
}

function placed(reader: DracoReader, triangles: DracoTriangles, head: DecoderHead): DracoPlace {
	const table = head.table;
	const indices = triangles.indices;
	if (!table.isWhole()) {
		reader.fail("its triangles are broken");
		return inSequence(0);
	}
	const order = head.byDegree ? dracoByDegree(table, indices) : dracoDepthFirst(table, indices);
	const valueAt: int32[] = new Array(triangles.points);
	for (let point: int32 = 0; point < triangles.points; point++) { valueAt[point] = 0; }
	for (let corner: int32 = 0; corner < (indices.length as int32); corner++) {
		valueAt[indices[corner]] = order.valueOf[table.vertexOf[corner]];
	}
	return { table: table, order: order, valueAt: valueAt };
}

// PointCloudDecoder::DecodePointAttributes.
function readAttributes(reader: DracoReader, triangles: DracoTriangles | null, points: int32): DracoValues[] {
	const decoders = reader.byte();
	const heads: DecoderHead[] = [];
	const seen: int32[] = [];
	for (let i: int32 = 0; i < decoders && triangles !== null && reader.ok(); i++) {
		heads.push(decoderHead(reader, triangles, seen));
	}
	const groups: DracoValues[][] = [];
	const all: DracoValues[] = [];
	for (let i: int32 = 0; i < decoders && reader.ok(); i++) {
		const count = reader.count();
		if (count < 1 || count > MOST_ATTRIBUTES - (all.length as int32)) {
			reader.fail(`it has more than ${MOST_ATTRIBUTES} attributes, or a decoder of none`);
			break;
		}
		const group: DracoValues[] = [];
		for (let j: int32 = 0; j < count && reader.ok(); j++) { group.push(new DracoValues(reader)); }
		for (const values of group) { values.readCoder(reader); }
		groups.push(group);
		for (const values of group) { all.push(values); }
	}
	const position = all.find((values: DracoValues): boolean => values.kind == DRACO_POSITION) ?? null;
	for (let i: int32 = 0; i < (groups.length as int32) && reader.ok(); i++) {
		const place = triangles === null ? inSequence(points) : placed(reader, triangles, heads[i]);
		if (!reader.ok()) { break; }
		for (const values of groups[i]) {
			if (!values.readIntegers(reader, place, position)) { break; }
		}
		for (const values of groups[i]) {
			if (reader.ok()) { const _read = values.readTransform(reader); }
		}
	}
	return all;
}

function readMesh(reader: DracoReader, corners: int32, points: int32): DracoMesh {
	const mesh: DracoMesh = { indices: [], attributes: [] };
	for (let i: int32 = 0; i < (HEADER.length as int32); i++) {
		if (reader.byte() != (HEADER.charCodeAt(i) as int32)) { reader.fail("it is no Draco stream"); }
	}
	const major = reader.byte();
	const minor = reader.byte();
	const geometry = reader.byte();
	const method = reader.byte();
	const flags = reader.word(2);
	if (!reader.ok()) { return mesh; }
	if (major != 2 || minor != 2) { reader.fail(`its bitstream is ${major}.${minor}, and glTF's is 2.2`); }
	if (geometry != TRIANGLES || (method != IN_SEQUENCE && method != BY_EDGES)) { reader.fail("it holds no triangles"); }
	if (corners % 3 != 0 || corners > MOST_CORNERS || Math.max(corners, points) > CORNERS_PER_BYTE * reader.left()) {
		reader.fail(`it is too short for ${corners} indices of ${points} vertices`);
	}
	if (reader.ok() && (flags & HAS_METADATA) != 0) { skipMetadata(reader); }
	if (!reader.ok()) { return mesh; }
	let triangles: DracoTriangles | null = null;
	if (method == IN_SEQUENCE) {
		mesh.indices = sequentialIndices(reader, corners, points);
	} else {
		const coding = reader.byte();
		if (coding != 0 && coding != VALENCE) {
			reader.fail("its triangles are coded in no known way");
			return mesh;
		}
		const built = new DracoTriangles(reader, corners);
		if (!built.open(coding == VALENCE)) { return mesh; }
		if (built.points != points) {
			reader.fail(`it holds ${built.points} vertices and its accessors count ${points}`);
			return mesh;
		}
		mesh.indices = built.indices;
		triangles = built;
	}
	if (!reader.ok()) { return mesh; }
	const attributes = readAttributes(reader, triangles, points);
	if (!reader.ok()) { return mesh; }
	for (const values of attributes) {
		mesh.attributes.push({
			id: values.id, components: values.components, componentType: values.componentType, bytes: values.bytes(),
		});
	}
	return mesh;
}

export function decodeDraco(source: Readonly<Span<uint8>>, corners: int32, points: int32): Result<DracoMesh, string> {
	const reader = new DracoReader(source.slice());
	const mesh = readMesh(reader, corners, points);
	return reader.ok() ? Result.ok(mesh) : Result.err(reader.why);
}
