// The buffer codecs of EXT_meshopt_compression and KHR_meshopt_compression, for an app that opens
// such glTF files, as gltfpack and Blender write them:
//
//     useMeshopt();                       // once, before the first load
//
// meshoptimizer's scalar decoders (zeux/meshoptimizer 67a14bf, src/vertexcodec.cpp, indexcodec.cpp,
// vertexfilter.cpp), with its checks against malformed data.
// Copyright (c) 2016-2026 Arseny Kapoulkine, MIT licence: meshoptimizer-LICENSE.md.

import { MeshoptError, MeshoptFilter, MeshoptMode, decodeMeshoptWith } from "./gltfPackedView";
import { decodeSequence, decodeTriangles } from "./meshopt/indexCodec";
import { decodeVertices } from "./meshopt/vertexCodec";
import {
	filterColor, filterExponential, filterOctahedral, filterQuaternion,
} from "./meshopt/vertexFilter";

export function useMeshopt(): void {
	decodeMeshoptWith(decodeMeshopt, "gltfWorker.ms -d:voidGltfMeshopt");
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
