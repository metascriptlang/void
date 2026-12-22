// A POINTS or LINES primitive as the quads Program.Line widens on screen (graphics3d.ms lineTo): one
// a segment, its corners at the start with the way to the end in their normal, and one a point, with
// no way to go. One pixel wide and unlit, as three.js draws them (GLTFLoader.js:3380-3440 @61de141).

import { Vec3 } from "../math/math3d";
import { addPoint } from "./bounds";
import { MeshData, Rgba, addTexturedVertex, addTriangle, hasRoomFor, vertexCount } from "./meshData";

export enum LineMode {
	Points,
	Lines,
	Loop,
	Strip,
}

export enum LineMeshError {
	Count,
	Capacity,
}

// The corners of `mode` over `corners` vertices: how many quads, or -1 for a count it cannot take.
function quadsOf(mode: LineMode, corners: int32): int32 {
	return match (mode) {
		LineMode.Points => corners,
		LineMode.Lines => corners % 2 == 0 ? corners / 2 : -1,
		LineMode.Loop => corners >= 2 ? corners : -1,
		LineMode.Strip => corners >= 2 ? corners - 1 : -1,
	};
}

// `order` names the vertices in turn; `colours` are gamma-encoded, one a vertex.
export function lineMesh(
	mode: LineMode,
	order: Readonly<Span<int32>>,
	positions: Readonly<Span<Vec3>>,
	colours: Readonly<Span<Rgba>>,
): Result<MeshData, LineMeshError> {
	const corners: int32 = order.length as int32;
	const quads: int32 = quadsOf(mode, corners);
	if (quads < 1) { return Result.err(LineMeshError.Count); }
	let data: MeshData = MeshData.withUvs();
	if (quads > 0x7fffffff / 6 || !data.hasRoomFor(quads * 4)) { return Result.err(LineMeshError.Capacity); }
	const step: int32 = mode == LineMode.Lines ? 2 : 1;
	for (let quad = 0; quad < quads; quad++) {
		const from: int32 = order[quad * step];
		const to: int32 = mode == LineMode.Points ? from : order[(quad * step + 1) % corners];
		const start: int32 = data.vertexCount();
		for (let corner = 0; corner < 4; corner++) {
			const atEnd: boolean = corner >= 2;
			const added = addTexturedVertex(data, positions[from], positions[to] - positions[from],
				{ u: atEnd ? 1.0 : 0.0, v: (corner % 2) as float32 }, atEnd ? colours[to] : colours[from]);
			if (!added.ok) { return Result.err(LineMeshError.Capacity); }
		}
		const first = addTriangle(data, start, start + 1, start + 2);
		const second = addTriangle(data, start + 2, start + 1, start + 3);
		if (!first.ok || !second.ok) { return Result.err(LineMeshError.Capacity); }
		addPoint(data.bounds, positions[to]);
	}
	return Result.ok(move data);
}
