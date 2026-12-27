import { stop } from "../stop";
import { SkinJoints } from "../skinJoints";
import { MorphStore } from "../morphStore";
import { Texture } from "../../gpu/texture";
import { ImageEntry } from "../../assets/imageLoad";
import { TextureMipData, TextureSampler2D } from "../textureMip";
import { TextureData, TextureId, TextureAlpha } from "../texture";
import { BINDING_LENGTH as GPU3D_BINDING_LENGTH } from "../../gpu/draw";
import { Material, UniformBlock } from "../material";
import { MeshData } from "../meshData";
import { PipelineCache, devicePipelines } from "../../gpu/pipeline";
import { DoorStorageBinding } from "../../gpu/doorGpu.ms";
import { RenderTarget } from "../../gpu/target";
import { UniformPool } from "../uniformPool";
import { Slots, LAST_GENERATION } from "../slots";
import { GpuMesh } from "./gpuMesh";
import { MeshTargets } from "./meshTargets";
import {
	BufferId, ImageId, ImageViewId, NO_BUFFER, NO_IMAGE, NO_SAMPLER, NO_VIEW, SamplerId,
} from "../../gpu/handles";

export struct GpuTexture {
	texture: Texture | null;
	sampler: SamplerId;
	samplerGeneration: int32;
}

export struct MipSampler {
	sampling: TextureSampler2D;
	id: SamplerId;
}

export struct DoomedTexture {
	image: ImageId;
	view: ImageViewId;
	generation: int32;
}

// Instance rows a compute pass wrote for a batch, from byte `rowOffset` of `rows`, and the byte in
// `records` of the indexed indirect record that counts them.
export struct RecordedRows {
	rows: BufferId;
	rowOffset: int32;
	records: BufferId;
	offset: int64;
}

export struct DoomedBuffer {
	buffer: BufferId;
	generation: int32;
}

export struct TextureStandIns {
	white: ImageId;
	whiteView: ImageViewId;
	flatNormal: ImageId;
	flatNormalView: ImageViewId;
	sampler: SamplerId;
	generation: int32;
}

export const NO_STAND_INS: TextureStandIns =
	{
		white: NO_IMAGE, whiteView: NO_VIEW, flatNormal: NO_IMAGE, flatNormalView: NO_VIEW,
		sampler: NO_SAMPLER, generation: 0,
	};

// `meshes` and `meshData` are one index space: meshData[i] is the CPU geometry mesh[i] was
// uploaded from, or an empty MeshData for a mesh whose data its owner keeps (the screen
// triangle, billboard instances). Everything with CPU data here comes back on its
// own after a context loss (rebuildMeshes); everything without is its owner's to rebuild.
// A slot's holders are Heaps' `Primitive.refCount`: the mesh or material goes when they reach 0.
// `…Pins` counts the holds among them that only their holder lets go: a mesh node's, a baked
// animation's, a material's hold on its textures. `materialBlocks` and `materialTextures` are the
// range and the textures each material was added with, whatever its fields say later; the
// textures MATERIAL_TEXTURE_ROLES to a material, by role. `textures`
// and `textureData` are one index space, as `meshes` and `meshData` are.
export interface DrawContext {
	readonly serial: int32;
	meshes: Vec<GpuMesh>;
	meshData: Vec<MeshData>;
	meshSlots: Slots;
	meshHolders: Vec<int32>;
	meshPins: Vec<int32>;
	meshTally: Vec<int32>;
	meshStorage: Vec<VertexStorage>;
	meshTargets: Vec<MeshTargets | null>;
	// A MeshInstances stream's rows as last written, the CPU copy its buffer is remade from after
	// a context loss or a growth, and that bounds and picks its instances; streamRevisions counts
	// its writes, so a node drawing it sees when its rows changed.
	streamRows: Vec<Vec<float32>>;
	streamRevisions: Vec<int32>;
	// A stream a compute pass writes (addStreamMesh with StreamWriter.Gpu): its buffer is made, and
	// remade after a context loss, with storage usage.
	streamOnGpu: Vec<boolean>;
	materials: Vec<Material>;
	materialSlots: Slots;
	materialHolders: Vec<int32>;
	materialPins: Vec<int32>;
	materialTally: Vec<int32>;
	materialBlocks: Vec<UniformBlock>;
	materialTextures: Vec<TextureId>;
	materialAppTextures: Vec<Vec<TextureId>>;
	textures: Vec<GpuTexture>;
	textureData: Vec<TextureData>;
	textureSlots: Slots;
	textureHolders: Vec<int32>;
	texturePins: Vec<int32>;
	textureTargets: Vec<RenderTarget | null>;
	textureAlphas: Vec<TextureAlpha>;
	doomedTextures: Vec<DoomedTexture>;
	doomedImages: Vec<ImageEntry>;
	samplers: Vec<SamplerId>;
	samplerGeneration: int32;
	standIns: TextureStandIns;
	textureMips: Vec<TextureMipData>;
	textureImages: Vec<ImageEntry | null>;
	// Texture slots whose image was still loading when it was last looked at.
	awaitedImages: int32[];
	// Texture slots whose image has its first level and still wants the others drawn.
	undrawnMips: Vec<int32>;
	mipSamplers: Vec<MipSampler>;
	uniforms: UniformPool;
	doomed: Vec<DoomedBuffer>;
	pipelines: PipelineCache;
	bindings: Vec<uint32>;
	// The rows of the draw being made (writeWorldRow), and the stream buffer every draw of a
	// frame appends its rows to, as Bevy's batches index one MeshUniform buffer: `rowFloats` is
	// its size, `rowFrame` the frame whose appends `rowsUsed` counts.
	rows: Vec<float32>;
	rowBuffer: BufferId;
	rowGeneration: int32;
	rowFloats: int32;
	rowsUsed: int32;
	rowFrame: uint32;
	// While `listActive`, the rows of a whole pass list (stageListRows) sit at `listOffset` of
	// `listBuffer`: `listCounts` is the row count of each draw in the list's order, `listNext`
	// the draw to come and `listCursor` the rows the draws before it took.
	listActive: boolean;
	listBuffer: BufferId;
	listOffset: int32;
	listCounts: Vec<int32>;
	listNext: int32;
	listCursor: int32;
	// While a batch draws from rows and a record the GPU wrote.
	recorded: RecordedRows | null;
	storage: Vec<DoorStorageBinding>;
	joints: SkinJoints;
	morphs: MorphStore;
	closed: boolean;
}

// How a mesh's vertex buffer is written. A Dynamic buffer is one update per frame away from its
// CPU data (`setMeshVertices`, `uploadDirtyMeshes`); Pending means the CPU data is newer than the
// buffer, and drawing such a mesh is refused rather than shown stale.
export enum VertexStorage {
	Immutable,
	Dynamic,
	Pending,
}

let contextSerials: int32 = 0;

// The uniform pool is sized here, once; reserveUniforms only hands out ranges of it.
export function withUniformCapacity(this typeof DrawContext, capacity: int32): DrawContext {
	return contextOf(UniformPool.withCapacity(capacity));
}

// The uniform pool starts at `initial` floats and grows when a reserve needs more, keeping every
// reserved block's offset (uniformPool.ms).
export function withGrowingUniforms(this typeof DrawContext, initial: int32): DrawContext {
	return contextOf(UniformPool.growing(initial));
}

function contextOf(uniforms: UniformPool): DrawContext {
	let bindings: Vec<uint32> = new Array(GPU3D_BINDING_LENGTH);
	for (let i = 0; i < GPU3D_BINDING_LENGTH; i++) {
		bindings[i] = 0;
	}
	let samplers: Vec<SamplerId> = new Array(SAMPLER_SETTINGS);
	for (let i = 0; i < SAMPLER_SETTINGS; i++) {
		samplers[i] = NO_SAMPLER;
	}
	if (contextSerials == LAST_GENERATION) {
		stop("a DrawContext has no serial left for a new context");
	}
	contextSerials = contextSerials + 1;
	return {
		serial: contextSerials,
		meshes: [],
		meshData: [],
		meshSlots: Slots.empty(),
		meshHolders: [],
		meshPins: [],
		meshTally: [],
		meshStorage: [],
		meshTargets: [],
		streamRows: [],
		streamRevisions: [],
		streamOnGpu: [],
		materials: [],
		materialSlots: Slots.empty(),
		materialHolders: [],
		materialPins: [],
		materialTally: [],
		materialBlocks: [],
		materialTextures: [],
		materialAppTextures: [],
		textures: [],
		textureData: [],
		textureSlots: Slots.empty(),
		textureHolders: [],
		texturePins: [],
		textureTargets: [],
		textureAlphas: [],
		doomedTextures: [],
		doomedImages: [],
		samplers: samplers,
		samplerGeneration: 0,
		standIns: NO_STAND_INS,
		textureMips: [],
		textureImages: [],
		awaitedImages: [],
		undrawnMips: [],
		mipSamplers: [],
		uniforms: uniforms,
		doomed: [],
		pipelines: devicePipelines(),
		bindings: bindings,
		rows: [],
		rowBuffer: NO_BUFFER,
		rowGeneration: 0,
		rowFloats: 0,
		rowsUsed: 0,
		rowFrame: 0,
		listActive: false,
		listBuffer: NO_BUFFER,
		listOffset: 0,
		listCounts: [],
		listNext: 0,
		listCursor: 0,
		recorded: null,
		storage: keptStorage(),
		joints: SkinJoints.empty(),
		morphs: MorphStore.empty(),
		closed: false,
	};
}

export const KEPT_ROWS_SLOT: int32 = 14;
export const MORPH_WEIGHTS_SLOT: int32 = 16;
export const MORPH_OFFSETS_SLOT: int32 = 17;
export const MORPH_DESCRIPTORS_SLOT: int32 = 18;

function keptStorage(): Vec<DoorStorageBinding> {
	let storage: Vec<DoorStorageBinding> = [];
	for (let i = 0; i <= MORPH_DESCRIPTORS_SLOT; i++) {
		storage.push({ buffer: NO_BUFFER, offset: 0, size: 0 });
	}
	return storage;
}

export const SAMPLER_SETTINGS: int32 = 6;

export function isClosed(this context: DrawContext): boolean {
	return context.closed;
}

export function requireOpen(this context: DrawContext, call: string): void {
	if (context.closed) { stopOnClosedContext(call); }
}

function stopOnClosedContext(call: string): void {
	stop(`${call} on a draw context that was closed`);
}
