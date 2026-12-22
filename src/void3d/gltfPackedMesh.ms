// What KHR_draco_mesh_compression packs into one buffer view, a primitive's triangles and vertices,
// and the decoder an app turns on with useDraco (draco.ms), so one that opens no such file links none.

// One attribute of every vertex, tightly packed, by the id the primitive names it with.
export interface DracoAttribute {
	id: int32;
	components: int32;
	// As an accessor's: 5120 to 5126.
	componentType: int32;
	bytes: Vec<uint8>;
}

export interface DracoMesh {
	indices: int32[];
	attributes: DracoAttribute[];
}

// `corners` and `points` are what the primitive's accessors count: a stream that holds another mesh
// is refused before anything is allocated for it.
export type DracoDecoder = Sendable<(
	source: Readonly<Span<uint8>>, corners: int32, points: int32,
) => Result<DracoMesh, string>>;

let decoder: DracoDecoder | null = null;
let codec: string | null = null;

// `named` as for decodeMeshoptWith.
export function decodeDracoWith(decode: DracoDecoder, named: string): void {
	decoder = decode;
	codec = named;
}

export function dracoDecoder(): DracoDecoder | null { return decoder; }

export function dracoCodec(): string | null { return codec; }
