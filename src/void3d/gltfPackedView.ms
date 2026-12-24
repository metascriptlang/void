// The buffer views EXT_meshopt_compression and KHR_meshopt_compression pack: what a document says
// of one, the checks before anything is allocated for it, and the decoder an app turns on with
// useMeshopt (meshopt.ms), so one that opens no such file links no codec.

export enum MeshoptMode { Attributes, Triangles, Indices }

export enum MeshoptFilter { None, Octahedral, Quaternion, Exponential, Color }

export enum MeshoptError { Header, Truncated, Trailing, Channel }

export struct PackedView {
	buffer: int32;
	byteOffset: int32;
	byteLength: int32;
	byteStride: int32;
	count: int32;
	mode: MeshoptMode;
	filter: MeshoptFilter;
}

export type MeshoptDecoder = Sendable<(
	source: Readonly<Span<uint8>>, target: Span<uint8>, count: int32, stride: int32,
	mode: MeshoptMode, filter: MeshoptFilter,
) => Result<void, MeshoptError>>;

let decoder: MeshoptDecoder | null = null;
let codec: string | null = null;

// `named` says how a page's Worker gets the same decoder, "gltfWorker.ms -d:<the define it is built
// with>": the packaging step reads it in the program (loader/shipAssets.ms). With any other name the
// page decodes on the frame.
export function decodeMeshoptWith(decode: MeshoptDecoder, named: string): void {
	decoder = decode;
	codec = named;
}

export function meshoptDecoder(): MeshoptDecoder | null { return decoder; }

export function meshoptCodec(): string | null { return codec; }

export function meshoptMode(name: string): MeshoptMode | null {
	return match (name) {
		"ATTRIBUTES" => MeshoptMode.Attributes,
		"TRIANGLES" => MeshoptMode.Triangles,
		"INDICES" => MeshoptMode.Indices,
		_ => null,
	};
}

// COLOR came with the Khronos extension (Bevy khr_meshopt_compression.rs:180 @451aa55b1).
export function meshoptFilter(name: string, khronos: boolean): MeshoptFilter | null {
	return match (name) {
		"" | "NONE" => MeshoptFilter.None,
		"OCTAHEDRAL" => MeshoptFilter.Octahedral,
		"QUATERNION" => MeshoptFilter.Quaternion,
		"EXPONENTIAL" => MeshoptFilter.Exponential,
		"COLOR" => khronos ? MeshoptFilter.Color : null,
		_ => null,
	};
}

// The fewest bytes a stream of `count` elements can take: a vertex block of 256 elements may be
// one control byte per 4 bytes of stride, a triangle and an index are a byte each. A shorter one
// is refused before its output, which may be a thousand times as large, is allocated.
const VERTEX_RATIO: int64 = 1024;

// Why `view` cannot be decoded into `target` bytes, or "" (Bevy khr_meshopt_compression.rs:98-212).
export function problem(this view: PackedView, sourceLength: int32, target: int32, targetStride: int32 | null): string {
	if (view.byteOffset < 0 || view.byteLength < 0 ||
		(view.byteOffset as int64) + view.byteLength > (sourceLength as int64)) {
		return "the packed bytes reach past their buffer";
	}
	const stride = view.byteStride;
	if (view.count < 1 || stride < 1 || (view.count as int64) * stride != (target as int64)) {
		return `count ${view.count} * byteStride ${stride} is not the view's ${target} bytes`;
	}
	if (targetStride !== null && targetStride != stride) {
		return `the view's byteStride ${targetStride} is not the packed ${stride}`;
	}
	if (view.mode == MeshoptMode.Attributes) {
		if (stride % 4 != 0 || stride > 256) { return `ATTRIBUTES byteStride ${stride} is not a multiple of 4 up to 256`; }
		if ((target as int64) > VERTEX_RATIO * view.byteLength) { return "the packed bytes are too few for the count"; }
	} else {
		if (stride != 2 && stride != 4) { return `an index byteStride is 2 or 4, not ${stride}`; }
		if (view.filter != MeshoptFilter.None) { return "a filter is for ATTRIBUTES only"; }
		if (view.mode == MeshoptMode.Triangles && view.count % 3 != 0) { return `TRIANGLES count ${view.count} is not a multiple of 3`; }
		if ((view.mode == MeshoptMode.Triangles ? view.count / 3 : view.count) > view.byteLength) {
			return "the packed bytes are too few for the count";
		}
	}
	return match (view.filter) {
		MeshoptFilter.Octahedral | MeshoptFilter.Color =>
			stride == 4 || stride == 8 ? "" : `this filter's byteStride is 4 or 8, not ${stride}`,
		MeshoptFilter.Quaternion => stride == 8 ? "" : `QUATERNION byteStride is 8, not ${stride}`,
		MeshoptFilter.None | MeshoptFilter.Exponential => "",
	};
}
