// Draw items and the tables they index. The renderer consumes a flat Span<DrawItem>, not the
// scene tree (docs/VOID3D.md, Porting rules): a scene flattens into items when its structure
// changes, and every frame only rewrites their world matrices.
//
// DrawContext owns everything items point into: GPU meshes, materials, textures, the uniform pool
// and the pipeline cache. Items and materials are plain values holding indices and handles.

import { Mat4 } from "../math/math3d";
import { familyOf, programFor, samplerCount, samplersIn, slotIn, textureCount, viewsIn } from "./appMaterial";
import { SkinPose, jointsLive } from "./skinPose";
import { SkinJoints, releaseSkinJoints } from "./skinJoints";
import { writePalette } from "./skinPalette";
import { SkinGeometry, boundsCurrent } from "./skinGeometry";
import { MeshLodPick } from "./meshLod";
import { CullingCollider } from "./frustum";
import {
	VertexLayout,
	SKIN_UNIFORM_SLOT,
	Program,
	drawsQuads,
	vertexLayoutOf,
	readsInstanceRows,
	doorProgram,
	builtDoorProgram,
	doorLayout,
	programRow,
	applyPipeline,
	applyBindings,
	applyUniforms,
	uniformStamp,
	draw,
	makeVertexBuffer,
	makeIndexBuffer,
	makeIndexBuffer32,
	GPU_STREAM_HAS_RECORD,
	makeDrawRecord,
	makeGpuStreamBuffer,
	makeStreamBuffer,
	drawCounted,
	makeTransientBuffer,
	updateBuffer,
	updateBufferRange,
	appendBuffer,
	destroyBuffer,
	destroyImage,
	makeImage,
	textureSlotMask,
	uniformBlockLength,
	ProgramKey,
	Preset,
	declares,
	MATERIAL_ALPHA_KILL,
	PBR_PARALLAX_STEPS,
	SHADOW_VIEW_SLOT,
	SHADOW_SAMPLER_SLOT,
	SPOT_SHADOW_VIEW_SLOT,
	SPOT_SHADOW_SAMPLER_SLOT,
	CUBE_SHADOW_VIEW_SLOT,
	ENV_DIFFUSE_VIEW_SLOT,
	REFLECTION_SAMPLER_SLOT,
	REFLECTION_VIEW_SLOT,
	ENV_SPECULAR_VIEW_SLOT,
	ENV_SAMPLER_SLOT,
	LIGHT_RECORDS_VIEW_SLOT,
	CLUSTER_RECORDS_VIEW_SLOT,
	CLUSTER_INDICES_VIEW_SLOT,
	CLUSTER_SAMPLER_SLOT,
	COOKIE_VIEW_SLOT,
	COOKIE_SAMPLER_SLOT,
	SCENE_DEPTH_VIEW_SLOT,
	SCENE_DEPTH_SAMPLER_SLOT,
	NORMAL_VIEW_SLOT,
	storesJoints,
} from "./gpu3d";
import {
	PassState,
	PixelFormat,
	contextGeneration,
	frameIndex,
	makeSampler,
	makeSamplerEx,
	anisotropyPortable,
	destroyView,
	makeTextureView,
	textureSlotMask as doorTextureSlotMask,
	destroySampler,
	passState,
	UNIFORM_SLOTS,
} from "../gpu/door";
import { applyStencilReference } from "../gpu/draw";
import { FilterMode, Wrap, BlendMode, RenderState, Compare } from "../gpu/state";
import { hasDevice } from "../gpu/feature";
import { Texture, TextureError, TextureSize, DetachedHandles, mipLevelCount, sizeOnDevice } from "../gpu/texture";
import { LoadState } from "../loader/load";
import { ImageEntry, holdImage, releaseImage } from "../assets/imageLoad";
import { ImageLevels, textureOf } from "../assets/imageTexture";
import {
	MAX_TEXTURE_MIP_LEVELS,
	TextureMipData,
	TextureMipFilter,
	TextureSampler2D,
	TextureSamplerError,
	SamplerCall,
} from "./textureMip";
import {
	TextureData,
	TextureId,
	TextureUploadError,
	TextureAlpha,
	NO_TEXTURE,
} from "./texture";

export struct GpuTexture {
	texture: Texture | null;
	sampler: uint32;
	samplerGeneration: int32;
}

export struct MipSampler {
	sampling: TextureSampler2D;
	id: uint32;
}

export struct DoomedTexture {
	image: uint32;
	view: uint32;
	generation: int32;
}
import {
	BINDING_VERTEX_BUFFER as GPU3D_BINDING_VERTEX_BUFFER,
	BINDING_VERTEX_OFFSET as GPU3D_BINDING_VERTEX_OFFSET,
	BINDING_INDEX_BUFFER as GPU3D_BINDING_INDEX_BUFFER,
	BINDING_VIEW as GPU3D_BINDING_VIEW,
	BINDING_SAMPLER as GPU3D_BINDING_SAMPLER,
	BINDING_LENGTH as GPU3D_BINDING_LENGTH,
} from "../gpu/draw";
import {
	Material,
	isDecalPhase,
	UniformBlock,
	TypedBlock,
	NO_UNIFORMS,
	MATERIAL_TEXTURE_ROLES,
	NORMAL_TEXTURE_ROLE,
	viewSlotOf,
	samplerSlotOf,
	colorRole,
} from "./material";
import { MeshData } from "./meshData";
import {
	STEP_STAGE_CUT, STEP_STAGE_ROWS, STEP_APPEND_ROWS, stepClock, endStep,
} from "./frameSteps";
import { BILLBOARD_INSTANCE_STRIDE } from "./billboard";
import { PipelineCache, IndexType, PipelineStanding, devicePipelines, pipelineAhead, pipelineFor } from "../gpu/pipeline";
import { DoorStorageBinding, doorAppendBufferOf } from "../gpu/doorGpu.ms";
import { applyStorageBindings } from "../gpu/draw";
import { TargetLayout, RenderTarget } from "../gpu/target";
import {
	UniformPool,
	UniformError,
	reserveRange,
	releaseRange,
	ownRange,
	closeUniformPool,
	disownRange,
	writeRange,
	uniformWrites,
	reserveBlock as reserveTypedBlock,
	writeBlock as writeTypedBlock,
} from "./uniformPool";
import { Slots, LAST_GENERATION, claim, vacate } from "./slots";

// GPU side of a mesh: buffer handles plus what sg_draw needs. `instanceBuffer` holds particle
// and billboard instances, 0 when not instanced; a quad layout has no vertex buffer, its
// programs make the corners from the vertex index, and its instances feed vertex buffer slot 0
// (bindItem). `indexBuffer` is 0 for a mesh drawn straight from its vertex buffer, and then
// `indexCount` is unread; when it is set the draw is indexed and takes `indexCount` elements.
// The CPU data a lost context rebuilds this from is the MeshData at the same index of
// `DrawContext.meshData` (addMeshData).
//
// `generation` is the GPU context these handles belong to, 0 for a mesh never uploaded here.
// It is what keeps rebuildMeshes from re-uploading a mesh that is already current — the first
// frame after create() is always a new context to the renderer, and without it every mesh
// would be uploaded twice and the first pair of buffers would leak.
export struct GpuMesh {
	layout: VertexLayout;
	vertexBuffer: uint32;
	instanceBuffer: uint32;
	indexBuffer: uint32;
	index32: boolean;
	// The indexed indirect record a GPU-written stream is drawn with, 0 for every other mesh.
	drawRecord: uint32;
	vertexCount: int32;
	indexCount: int32;
	instanceCount: int32;
	instanceCapacity: int32;
	generation: int32;
	// sokol's frame of the last write into a stream's buffer, 0 before one (frameIndex).
	writtenFrame: uint32;
}

export function logicalElementCount(this context: DrawContext, index: int32): int32 {
	if (context.meshData[index].vertexCount() == 0) {
		return context.meshes[index].elementCount();
	}
	return context.meshData[index].isIndexed() ? context.meshData[index].indexCount() :
		context.meshData[index].vertexCount();
}

export function isIndexed(this mesh: GpuMesh): boolean {
	return mesh.indexBuffer != 0;
}

export function indexType(this mesh: GpuMesh): IndexType {
	if (!mesh.isIndexed()) { return IndexType.None; }
	return mesh.index32 ? IndexType.Uint32 : IndexType.Uint16;
}

// What sg_draw counts: index elements when indexed, vertices otherwise.
export function elementCount(this mesh: GpuMesh): int32 {
	return mesh.isIndexed() ? mesh.indexCount : mesh.vertexCount;
}

// A mesh or a material of a DrawContext, named as M6 names a node (slots.ms). It names nothing
// once its last holder has released it.
export struct MeshId {
	store: int32;
	index: int32;
	generation: int32;
}

export struct MaterialId {
	store: int32;
	index: int32;
	generation: int32;
}

export const NO_MESH: MeshId = { store: 0, index: -1, generation: 0 };
export const NO_MATERIAL: MaterialId = { store: 0, index: -1, generation: 0 };

export struct DrawRange {
	base: int32;
	count: int32;
}

export struct DrawItem {
	mesh: MeshId;
	material: MaterialId;
	world: Mat4;
	order: int32;
	skin: SkinPose | null;
	skinGeometry: SkinGeometry | null;
	skinPalette: int32;
	range: DrawRange | null;
	instances: InstanceRun | null;
	lod: MeshLodPick | null;
	lodCulled: boolean;
	lodSource: int32 | null;
	lodRatio: float64;
	notShadowCaster: boolean;
	notShadowReceiver: boolean;
	// The shape the item is culled by in place of its mesh bounds (scene.ms setCullingCollider);
	// null culls by the bounds.
	collider: CullingCollider | null;
}

export function programOf(
	this item: Readonly<DrawItem>,
	drawn: Readonly<Span<ProgramKey>>,
): ProgramKey {
	return receivedBy(drawn[item.material.index], item.notShadowReceiver);
}

// The key a material's item draws with: a non-receiver draws it unshadowed.
export function receivedBy(key: ProgramKey, notReceiver: boolean): ProgramKey {
	return notReceiver && key.shadowed ? { ...key, shadowed: false, shadowPcf5: false } : key;
}

// The instance rows a mesh item draws its mesh once each for, in place of the one row its world
// matrix makes: `count` rows of the MeshInstances stream `stream` from row `first`
// (docs/PARTICLES-RENDER.md A.2.1).
export struct InstanceRun {
	stream: MeshId;
	first: int32;
	count: int32;
}

export function validRange(this item: Readonly<DrawItem>, total: int32): boolean {
	const range = item.range;
	return range === null || (range.base >= 0 && range.count >= 0 &&
		range.base <= total && range.count <= total - range.base);
}

export function validInstances(
	this item: Readonly<DrawItem>,
	context: DrawContext,
	program: ProgramKey,
): boolean {
	const run = item.instances;
	if (run === null) { return true; }
	if (program.skinned || !readsInstanceRows(vertexLayoutOf(program)) ||
		!context.hasMesh(run.stream)) {
		return false;
	}
	const stream: GpuMesh = context.meshes[run.stream.index];
	return stream.layout == VertexLayout.MeshInstances && run.first >= 0 &&
		run.count >= 0 && run.first <= stream.instanceCount &&
		run.count <= stream.instanceCount - run.first;
}

export function skinPoseOf(this item: Readonly<DrawItem>): Readonly<SkinPose> | null {
	const geometry = item.skinGeometry;
	return geometry === null ? item.skin : geometry.pose;
}

export function validSkin(this item: Readonly<DrawItem>, program: ProgramKey): boolean {
	const geometry = item.skinGeometry;
	if (geometry !== null && (item.skin !== null || !geometry.boundsCurrent())) { return false; }
	const pose = item.skinPoseOf();
	if (!program.skinned) { return pose === null; }
	if (pose === null || !pose.ready || item.skinPalette < 0 ||
		item.skinPalette >= pose.palettes.length || !pose.jointsLive()) { return false; }
	return !program.jointStorage || item.jointBase() >= 0;
}

export struct DoomedBuffer {
	buffer: uint32;
	generation: int32;
}

struct TextureStandIns {
	white: uint32;
	whiteView: uint32;
	flatNormal: uint32;
	flatNormalView: uint32;
	sampler: uint32;
	generation: int32;
}

const NO_STAND_INS: TextureStandIns =
	{ white: 0, whiteView: 0, flatNormal: 0, flatNormalView: 0, sampler: 0, generation: 0 };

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
	samplers: Vec<uint32>;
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
	rowBuffer: uint32;
	rowGeneration: int32;
	rowFloats: int32;
	rowsUsed: int32;
	rowFrame: uint32;
	// While `listActive`, the rows of a whole pass list (stageListRows) sit at `listOffset` of
	// `listBuffer`: `listCounts` is the row count of each draw in the list's order, `listNext`
	// the draw to come and `listCursor` the rows the draws before it took.
	listActive: boolean;
	listBuffer: uint32;
	listOffset: int32;
	listCounts: Vec<int32>;
	listNext: int32;
	listCursor: int32;
	storage: Vec<DoorStorageBinding>;
	joints: SkinJoints;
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

export enum MeshWriteError {
	StaleMesh,
	ForeignMesh,
	NotDynamic,
	Shape,
	BufferRefused,
	WrittenThisFrame,
}

export enum MeshUploadError {
	EmptyMesh,
	VertexBufferRefused,
	IndexBufferRefused,
	Unrebuildable,
	InvalidIndices,
}

export enum HandleError {
	StaleMesh,
	StaleMaterial,
	OnlyPinned,
	NotPinned,
	StaleTexture,
	ForeignMesh,
	ForeignMaterial,
	ForeignTexture,
}

export enum MaterialError {
	ReleasedUniforms,
	SharedUniforms,
	StaleTexture,
	TextureNamedTwice,
	TextureNotSampled,
	ForeignTexture,
	ForeignUniforms,
	PremultipliedTexture,
	StraightTexture,
	StraightBlend,
	NoAlphaKill,
	BadParallaxSteps,
	UndeclaredProgram,
	// A Decal-phase pass writes or tests depth; the decal pass has no depth attachment, the scene
	// depth being the texture it reads.
	DecalDepth,
	// The decal program outside the decal phases, the passes that bind the depth it reads.
	DecalPhase,
	// appTextures does not hold one texture per texture the family's segments add, or holds
	// fewer textures than they add samplers.
	AppTextureCount,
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
	let samplers: Vec<uint32> = new Array(SAMPLER_SETTINGS);
	for (let i = 0; i < SAMPLER_SETTINGS; i++) {
		samplers[i] = 0;
	}
	if (contextSerials == LAST_GENERATION) {
		console.log("void3d: a DrawContext has no serial left for a new context");
		unreachable;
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
		rowBuffer: 0,
		rowGeneration: 0,
		rowFloats: 0,
		rowsUsed: 0,
		rowFrame: 0,
		listActive: false,
		listBuffer: 0,
		listOffset: 0,
		listCounts: [],
		listNext: 0,
		listCursor: 0,
		storage: keptStorage(),
		joints: SkinJoints.empty(),
		closed: false,
	};
}

export const KEPT_ROWS_SLOT: int32 = 14;

function keptStorage(): Vec<DoorStorageBinding> {
	let storage: Vec<DoorStorageBinding> = [];
	for (let i = 0; i <= KEPT_ROWS_SLOT; i++) { storage.push({ buffer: 0, offset: 0, size: 0 }); }
	return storage;
}

export function issuedMesh(this context: DrawContext, id: MeshId): boolean {
	return id.store == context.serial;
}

export function issuedMaterial(this context: DrawContext, id: MaterialId): boolean {
	return id.store == context.serial;
}

export function issuedTexture(this context: DrawContext, id: TextureId): boolean {
	return id.store == context.serial;
}

export function hasMesh(this context: DrawContext, id: MeshId): boolean {
	if (context.closed || !context.issuedMesh(id)) { return false; }
	return context.meshSlots.isCurrent(id.index, id.generation);
}

export function hasMaterial(this context: DrawContext, id: MaterialId): boolean {
	if (context.closed || !context.issuedMaterial(id)) { return false; }
	return context.materialSlots.isCurrent(id.index, id.generation);
}

function meshRefusal(this context: DrawContext, id: MeshId): HandleError {
	return context.issuedMesh(id) ? HandleError.StaleMesh : HandleError.ForeignMesh;
}

function materialRefusal(this context: DrawContext, id: MaterialId): HandleError {
	return context.issuedMaterial(id) ? HandleError.StaleMaterial : HandleError.ForeignMaterial;
}

function textureRefusal(this context: DrawContext, id: TextureId): HandleError {
	return context.issuedTexture(id) ? HandleError.StaleTexture : HandleError.ForeignTexture;
}

export function liveMeshes(this context: DrawContext): int32 {
	return context.meshSlots.liveCount();
}

export function liveMaterials(this context: DrawContext): int32 {
	return context.materialSlots.liveCount();
}

// The caller holds the new mesh once.
function newMesh(context: DrawContext, mesh: GpuMesh, data: MeshData): MeshId {
	const index: int32 = claim(context.meshSlots);
	if (index == (context.meshes.length as int32)) {
		context.meshes.push(mesh);
		context.meshData.push(data);
		context.meshHolders.push(1);
		context.meshPins.push(0);
		context.meshTally.push(0);
		context.meshStorage.push(VertexStorage.Immutable);
		context.streamRows.push([]);
		context.streamRevisions.push(0);
		context.streamOnGpu.push(false);
	} else {
		context.meshes[index] = mesh;
		context.meshData[index] = data;
		context.meshHolders[index] = 1;
		context.meshPins[index] = 0;
		context.meshTally[index] = 0;
		context.meshStorage[index] = VertexStorage.Immutable;
		context.streamRows[index] = [];
		context.streamRevisions[index] = 0;
		context.streamOnGpu[index] = false;
	}
	return {
		store: context.serial,
		index: index,
		generation: context.meshSlots.generations[index],
	};
}

// A mesh with no CPU data here. Whose buffers they are is the mesh's generation:
// EXTERNAL_GENERATION (fullscreen, billboards) keeps them the caller's, never rebuilt and never
// destroyed here; any other makes them the context's, which dooms them when the mesh is freed and
// remakes them after a context loss. Only a stream can be remade from nothing, so any other mesh
// that is not the caller's is refused, and so is one that names buffers made in no context.
export function addMesh(context: DrawContext, mesh: GpuMesh): Result<MeshId, MeshUploadError> {
	if (context.closed) { stopOnClosedContext("addMesh"); }
	if (mesh.generation != EXTERNAL_GENERATION && !mesh.isStream()) {
		return Result.err(MeshUploadError.Unrebuildable);
	}
	const buffers: boolean =
		mesh.vertexBuffer != 0 || mesh.indexBuffer != 0 || mesh.instanceBuffer != 0;
	if (mesh.generation == 0 && buffers) { return Result.err(MeshUploadError.Unrebuildable); }
	return Result.ok(newMesh(context, mesh, MeshData.empty()));
}

function layoutOf(this data: MeshData): VertexLayout {
	if (data.hasUvB) {
		if (data.hasSkin) {
			return data.hasTangents
				? VertexLayout.SkinLitTexturedTangentUvB : VertexLayout.SkinLitTexturedUvB;
		}
		return data.hasTangents ? VertexLayout.LitTexturedTangentUvB : VertexLayout.LitTexturedUvB;
	}
	if (data.hasSkin) {
		if (data.hasTangents) { return VertexLayout.SkinLitTexturedTangent; }
		return data.hasUvs ? VertexLayout.SkinLitTextured : VertexLayout.SkinLit;
	}
	if (data.hasTangents) { return VertexLayout.LitTexturedTangent; }
	return data.hasUvs ? VertexLayout.LitTextured : VertexLayout.Lit;
}

// The GpuMesh that `data` describes once its buffers exist. Pure: what the counts and the
// indexed flag are is decided here, so the rebuild path can be checked without a GPU.
export function meshFor(
	this data: MeshData,
	vertexBuffer: uint32,
	indexBuffer: uint32,
	generation: int32,
): GpuMesh {
	return {
		layout: data.layoutOf(),
		vertexBuffer: vertexBuffer,
		instanceBuffer: 0,
		indexBuffer: data.isIndexed() ? indexBuffer : (0 as uint32),
		index32: data.wideIndices !== null,
		vertexCount: data.vertexCount(),
		indexCount: data.indexCount(),
		instanceCount: 1,
		instanceCapacity: 0,
		generation: generation,
		writtenFrame: 0,
	};
}

// A mesh whose buffers the caller made and keeps: `EXTERNAL_GENERATION` says so on the mesh
// itself, which is what keeps `uploadMesh` away from it — an empty MeshData would zero its
// handles. Defaulting the rest here is what keeps the next field added to GpuMesh from being
// silently zero at a hand-written literal (docs/VOID3D.md, Compiler notes).
export const EXTERNAL_GENERATION: int32 = -1;

// The vertices a quad layout draws per instance: PARTICLE_CORNERS in shader3d.ms.
export const QUAD_VERTEX_COUNT: int32 = 6;
const QUAD_INDICES: uint16[QUAD_VERTEX_COUNT] = [0, 1, 2, 3, 4, 5];

export function fullscreen(
	this typeof GpuMesh,
	vertexBuffer: uint32,
	vertexCount: int32,
): GpuMesh {
	return {
		layout: VertexLayout.Fullscreen,
		vertexBuffer: vertexBuffer,
		instanceBuffer: 0,
		indexBuffer: 0,
		vertexCount: vertexCount,
		indexCount: 0,
		instanceCount: 1,
		instanceCapacity: 0,
		generation: EXTERNAL_GENERATION,
		writtenFrame: 0,
	};
}

function quadMesh(
	layout: VertexLayout,
	instanceBuffer: uint32,
	instanceCount: int32,
	instanceCapacity: int32,
	generation: int32,
): GpuMesh {
	return {
		layout: layout,
		vertexBuffer: 0,
		instanceBuffer: instanceBuffer,
		indexBuffer: 0,
		vertexCount: QUAD_VERTEX_COUNT,
		indexCount: 0,
		instanceCount: instanceCount,
		instanceCapacity: instanceCapacity,
		generation: generation,
		writtenFrame: 0,
	};
}

export function billboards(
	this typeof GpuMesh,
	instanceBuffer: uint32,
	instanceCount: int32,
): GpuMesh {
	return quadMesh(VertexLayout.Billboard, instanceBuffer, instanceCount, 0, EXTERNAL_GENERATION);
}

export function isQuadShaped(this mesh: GpuMesh): boolean {
	return mesh.vertexBuffer == 0 && mesh.vertexCount == QUAD_VERTEX_COUNT &&
		(mesh.instanceBuffer != 0 || mesh.instanceCount == 0);
}

export function hasNothingToDraw(this mesh: GpuMesh): boolean {
	return mesh.elementCount() == 0 || mesh.instanceCount == 0;
}

export function isStale(this mesh: GpuMesh, generation: int32): boolean {
	return mesh.generation != EXTERNAL_GENERATION && mesh.generation != generation;
}

// The same mesh with nothing to draw and no generation, so a refused upload draws nothing and
// stays stale for the next rebuild rather than drawing wrong triangles.
function drawsNothing(this mesh: GpuMesh): GpuMesh {
	return {
		...mesh,
		vertexBuffer: 0,
		indexBuffer: 0,
		vertexCount: 0,
		indexCount: 0,
		generation: 0,
	};
}

// Makes the buffers for mesh `index` from its CPU data and points the GpuMesh at them. The
// buffers it replaces are doomed (doomBuffersOf), so a live mesh uploaded again leaks nothing and
// one whose context was lost drops them at the next beginFrame.
//
// A buffer the driver refuses comes back as handle 0. That must not reach `meshFor`: whether a
// GpuMesh is indexed is read off `indexBuffer`, so an indexed mesh whose index buffer was
// refused would silently become a non-indexed draw over an indexed vertex array — 194 wrong
// triangles instead of 292 right ones, with no diagnostic. The mesh is emptied instead.
function uploadMesh(context: DrawContext, index: int32): Result<int32, MeshUploadError> {
	doomBuffersOf(context, context.meshes[index]);
	if (!context.meshData[index].validIndices()) {
		context.meshes[index] = context.meshes[index].drawsNothing();
		return Result.err(MeshUploadError.InvalidIndices);
	}
	// sokol validates a buffer's size > 0 and panics rather than returning an invalid id, so an
	// empty mesh must never reach the driver.
	if (context.meshData[index].vertexCount() == 0) {
		context.meshes[index] = context.meshes[index].drawsNothing();
		return Result.err(MeshUploadError.EmptyMesh);
	}
	const dynamic: boolean = context.meshStorage[index] != VertexStorage.Immutable;
	const vertexBuffer: uint32 = dynamic
		? makeStreamBuffer(context.meshData[index].vertices.length as int32)
		: makeVertexBuffer(context.meshData[index].vertices);
	if (dynamic) { context.meshStorage[index] = VertexStorage.Pending; }
	let indexBuffer: uint32 = 0;
	if (context.meshData[index].isIndexed()) {
		if (context.meshData[index].wideIndices !== null) {
			indexBuffer = makeIndexBuffer32(context.meshData[index].wideIndices);
		} else {
			indexBuffer = makeIndexBuffer(context.meshData[index].indices);
		}
	}
	if (vertexBuffer == 0) {
		if (indexBuffer != 0) { destroyBuffer(indexBuffer); }
		context.meshes[index] = context.meshes[index].drawsNothing();
		return Result.err(MeshUploadError.VertexBufferRefused);
	}
	if (context.meshData[index].isIndexed() && indexBuffer == 0) {
		destroyBuffer(vertexBuffer);
		context.meshes[index] = context.meshes[index].drawsNothing();
		return Result.err(MeshUploadError.IndexBufferRefused);
	}
	context.meshes[index] = context.meshData[index].meshFor(
		vertexBuffer,
		indexBuffer,
		contextGeneration(),
	);
	return Result.ok(index);
}

// Takes a copy of `data`, since storing a MeshData in the table copies its two Vec (CODE-STYLE
// §5), and uploads it. A refused upload frees the slot: the caller gets no id to release it with.
export function addMeshData(
	context: DrawContext,
	data: MeshData,
): Result<MeshId, MeshUploadError> {
	if (context.closed) { stopOnClosedContext("addMeshData"); }
	if (!data.validIndexStorage()) { return Result.err(MeshUploadError.InvalidIndices); }
	const id: MeshId = newMesh(context, data.meshFor(0, 0, 0), data);
	const uploaded: Result<int32, MeshUploadError> = uploadMesh(context, id.index);
	if (!uploaded.ok) {
		freeMesh(context, id.index);
		return Result.err(uploaded.error);
	}
	return Result.ok(id);
}

// A mesh whose vertices an app rewrites after the upload (morph targets). The buffer is made
// empty and filled by the first `uploadDirtyMeshes`, because a dynamic sokol buffer takes no
// initial data and one update per frame; until then the mesh is Pending and refuses to draw.
// A lost context remakes it the same way, from the current CPU data.
export function addDynamicMeshData(
	context: DrawContext,
	data: MeshData,
): Result<MeshId, MeshUploadError> {
	if (context.closed) { stopOnClosedContext("addDynamicMeshData"); }
	if (!data.validIndexStorage()) { return Result.err(MeshUploadError.InvalidIndices); }
	const id: MeshId = newMesh(context, data.meshFor(0, 0, 0), data);
	context.meshStorage[id.index] = VertexStorage.Pending;
	const uploaded: Result<int32, MeshUploadError> = uploadMesh(context, id.index);
	if (!uploaded.ok) {
		freeMesh(context, id.index);
		return Result.err(uploaded.error);
	}
	return Result.ok(id);
}

// The CPU half of a dynamic mesh's update: the mesh keeps `source`'s vertices and bounds, so
// bounds, picking, culling and a context rebuild all read what the next upload writes. The
// indices and the vertex format cannot change.
export function setMeshVertices(
	context: DrawContext,
	id: MeshId,
	source: Readonly<MeshData>,
): Result<int32, MeshWriteError> {
	if (context.closed) { stopOnClosedContext("setMeshVertices"); }
	if (!context.hasMesh(id)) {
		return Result.err(
			context.issuedMesh(id) ? MeshWriteError.StaleMesh : MeshWriteError.ForeignMesh,
		);
	}
	const index: int32 = id.index;
	if (context.meshStorage[index] == VertexStorage.Immutable) {
		return Result.err(MeshWriteError.NotDynamic);
	}
	if (context.meshData[index].vertices.length != source.vertices.length ||
		context.meshData[index].indexCount() != source.indexCount() ||
		context.meshData[index].hasUvs != source.hasUvs ||
		context.meshData[index].hasTangents != source.hasTangents ||
		context.meshData[index].hasUvB != source.hasUvB ||
		context.meshData[index].hasSkin != source.hasSkin) {
		return Result.err(MeshWriteError.Shape);
	}
	for (let i = 0; i < source.vertices.length; i++) {
		context.meshData[index].vertices[i] = source.vertices[i];
	}
	context.meshData[index].bounds = source.bounds;
	context.meshStorage[index] = VertexStorage.Pending;
	return Result.ok(source.vertexCount());
}

// The GPU half: writes every Pending mesh's vertices into its buffer and answers how many;
// renderer.ms beginFrame calls it after the scene refresh and before the first pass.
export function uploadDirtyMeshes(context: DrawContext): Result<int32, MeshWriteError> {
	if (context.closed) { stopOnClosedContext("uploadDirtyMeshes"); }
	let written: int32 = 0;
	for (let i = 0; i < (context.meshes.length as int32); i++) {
		if (context.meshHolders[i] == 0 || context.meshStorage[i] != VertexStorage.Pending) {
			continue;
		}
		if (context.meshes[i].isStream()) {
			if (context.meshes[i].isStale(contextGeneration()) && !remakeStream(context, i).ok) {
				return Result.err(MeshWriteError.BufferRefused);
			}
			if (!uploadKeptRows(context, i)) { return Result.err(MeshWriteError.BufferRefused); }
			written = written + 1;
			continue;
		}
		if (context.meshes[i].isStale(contextGeneration())) {
			if (!uploadMesh(context, i).ok) { return Result.err(MeshWriteError.BufferRefused); }
		}
		const frame: uint32 = frameIndex();
		if (context.meshes[i].writtenFrame == frame) {
			return Result.err(MeshWriteError.WrittenThisFrame);
		}
		if (!updateBuffer(context.meshes[i].vertexBuffer, context.meshData[i].vertices)) {
			return Result.err(MeshWriteError.BufferRefused);
		}
		context.meshes[i].writtenFrame = frame;
		context.meshStorage[i] = VertexStorage.Dynamic;
		written = written + 1;
	}
	return Result.ok(written);
}

export const STREAM_INSTANCE_STRIDE: int32 = 8;
// A mesh instance row: the world affine's three rows, then a straight RGBA colour the mesh's
// vertex colour is multiplied by (shader3d.ms instanceWorld).
export const MESH_INSTANCE_STRIDE: int32 = 16;

export enum StreamError {
	StaleMesh,
	NotAStream,
	OverCapacity,
	ShortInstances,
	BufferRefused,
	WrittenThisFrame,
	ForeignMesh,
	// gpuStreamBuffers on a stream the CPU writes.
	WrittenOnCpu,
}

// Who writes a stream's instances: the CPU through writeStream, or a compute pass into
// gpuStreamBuffers, as Godot's GPU particles fill their MultiMesh's instance buffer
// (particles_storage.cpp, _particles_update_instance_buffer @e7cfa29).
export enum StreamWriter {
	Cpu,
	Gpu,
}

export function isStream(this mesh: GpuMesh): boolean {
	return mesh.instanceCapacity > 0;
}

function streamStride(layout: VertexLayout): int32 {
	if (layout == VertexLayout.Particle) { return STREAM_INSTANCE_STRIDE; }
	if (layout == VertexLayout.ParticleVisual) { return 36; }
	if (layout == VertexLayout.MeshInstances) { return MESH_INSTANCE_STRIDE; }
	if (layout == VertexLayout.Billboard) { return BILLBOARD_INSTANCE_STRIDE; }
	console.error(`void3d: ${layout.toString()} is not a particle stream layout`);
	unreachable;
}

export function streamMesh(
	this typeof GpuMesh,
	capacity: int32,
	instanceBuffer: uint32,
	generation: int32,
	layout: VertexLayout = VertexLayout.Particle,
): GpuMesh {
	const _stride = streamStride(layout);
	return quadMesh(layout, instanceBuffer, 0, capacity, generation);
}

function remakeStream(context: DrawContext, index: int32): Result<int32, StreamError> {
	doomBuffersOf(context, context.meshes[index]);
	const capacity: int32 = context.meshes[index].instanceCapacity;
	const layout = context.meshes[index].layout;
	const floats: int32 = capacity * streamStride(layout);
	const instances: uint32 = context.streamOnGpu[index] ?
		makeGpuStreamBuffer(floats) : makeStreamBuffer(floats);
	if (instances == 0) {
		context.meshes[index] = GpuMesh.streamMesh(capacity, 0, 0, layout);
		return Result.err(StreamError.BufferRefused);
	}
	context.meshes[index] = GpuMesh.streamMesh(capacity, instances, contextGeneration(), layout);
	if (context.streamOnGpu[index] && GPU_STREAM_HAS_RECORD) {
		context.meshes[index].indexBuffer = makeIndexBuffer(QUAD_INDICES[0..QUAD_VERTEX_COUNT]);
		context.meshes[index].indexCount = QUAD_VERTEX_COUNT;
		context.meshes[index].drawRecord = makeDrawRecord();
		if (context.meshes[index].indexBuffer == 0 || context.meshes[index].drawRecord == 0) {
			doomBuffersOf(context, context.meshes[index]);
			context.meshes[index] = GpuMesh.streamMesh(capacity, 0, 0, layout);
			return Result.err(StreamError.BufferRefused);
		}
	}
	const rows: int32 = keptRowCount(context, index);
	if (rows > 0) {
		context.meshes[index].instanceCount = rows;
		context.meshStorage[index] = VertexStorage.Pending;
	}
	return Result.ok(index);
}

function keptRowCount(context: DrawContext, index: int32): int32 {
	return (context.streamRows[index].length as int32) / streamStride(context.meshes[index].layout);
}

function uploadKeptRows(context: DrawContext, index: int32): boolean {
	const length: int32 = keptRowCount(context, index) * streamStride(context.meshes[index].layout);
	if (!updateBuffer(context.meshes[index].instanceBuffer, context.streamRows[index][0..length])) {
		return false;
	}
	context.meshes[index].writtenFrame = frameIndex();
	context.meshStorage[index] = VertexStorage.Immutable;
	return true;
}

// A refused buffer frees the slot, as a refused addMeshData does.
export function addStreamMesh(
	context: DrawContext,
	capacity: int32,
	layout: VertexLayout = VertexLayout.Particle,
	writer: StreamWriter = StreamWriter.Cpu,
): Result<MeshId, StreamError> {
	if (context.closed) { stopOnClosedContext("addStreamMesh"); }
	if (capacity <= 0 || capacity > 2147483647 / streamStride(layout)) {
		return Result.err(StreamError.OverCapacity);
	}
	const id: MeshId = newMesh(
		context, GpuMesh.streamMesh(capacity, 0, 0, layout), MeshData.empty(),
	);
	context.streamOnGpu[id.index] = writer == StreamWriter.Gpu;
	const made: Result<int32, StreamError> = remakeStream(context, id.index);
	if (!made.ok) {
		freeMesh(context, id.index);
		return Result.err(made.error);
	}
	return Result.ok(id);
}

// Makes room for at least `capacity` instances: a larger stream is remade at the next power of
// two and keeps nothing of its old contents, which the next writeStream fills, except a
// MeshInstances stream, which is refilled from its kept rows; a stream that already holds
// `capacity` is left as it is.
export function reserveStream(
	context: DrawContext,
	id: MeshId,
	capacity: int32,
): Result<int32, StreamError> {
	if (context.closed) { stopOnClosedContext("reserveStream"); }
	if (!context.hasMesh(id)) {
		return Result.err(context.issuedMesh(id) ? StreamError.StaleMesh : StreamError.ForeignMesh);
	}
	const index: int32 = id.index;
	if (!context.meshes[index].isStream()) { return Result.err(StreamError.NotAStream); }
	const layout = context.meshes[index].layout;
	if (capacity <= 0 || capacity > 2147483647 / streamStride(layout)) {
		return Result.err(StreamError.OverCapacity);
	}
	const held: int32 = context.meshes[index].instanceCapacity;
	if (capacity <= held) { return Result.ok(held); }
	let grown: int32 = held;
	while (grown < capacity) {
		grown = grown > 1073741823 ? capacity : grown * 2;
	}
	if (grown > 2147483647 / streamStride(layout)) { grown = capacity; }
	context.meshes[index].instanceCapacity = grown;
	const _remade: int32 = try remakeStream(context, index);
	return Result.ok(grown);
}

// A stream whose handles are from an older context is made again first: the write that follows
// a context loss is also its rebuild. sokol takes one update per buffer per frame and panics on a
// second in a debug build, so a second write in one frame is refused here instead.
export function writeStream(
	context: DrawContext,
	id: MeshId,
	instances: Readonly<Span<float32>>,
	count: int32,
): Result<int32, StreamError> {
	if (context.closed) { stopOnClosedContext("writeStream"); }
	if (!context.hasMesh(id)) {
		return Result.err(context.issuedMesh(id) ? StreamError.StaleMesh : StreamError.ForeignMesh);
	}
	const index: int32 = id.index;
	if (!context.meshes[index].isStream()) { return Result.err(StreamError.NotAStream); }
	if (count < 0 || count > context.meshes[index].instanceCapacity) {
		return Result.err(StreamError.OverCapacity);
	}
	const length: int32 = count * streamStride(context.meshes[index].layout);
	if ((instances.length as int32) < length) { return Result.err(StreamError.ShortInstances); }
	if (context.meshes[index].isStale(contextGeneration())) {
		const _remade: int32 = try remakeStream(context, index);
	}
	if (count == 0) {
		context.meshes[index].instanceCount = 0;
		context.meshStorage[index] = VertexStorage.Immutable;
		keepRows(context, index, instances[0..0]);
		return Result.ok(0);
	}
	const frame: uint32 = frameIndex();
	if (context.meshes[index].writtenFrame == frame) {
		return Result.err(StreamError.WrittenThisFrame);
	}
	if (!updateBuffer(context.meshes[index].instanceBuffer, instances[0..length])) {
		context.meshes[index].instanceCount = 0;
		return Result.err(StreamError.BufferRefused);
	}
	context.meshes[index].instanceCount = count;
	context.meshes[index].writtenFrame = frame;
	context.meshStorage[index] = VertexStorage.Immutable;
	keepRows(context, index, instances[0..length]);
	return Result.ok(count);
}

// The buffers of a stream a compute pass writes this frame, remade first when a context loss made
// them stale: the pass fills `instances` and the first two words of `record`, the index and instance
// counts of an indexed indirect draw; the other three stay 0.
export struct GpuStreamBuffers {
	instances: uint32;
	record: uint32;
}

export function gpuStreamBuffers(context: DrawContext, id: MeshId): Result<GpuStreamBuffers, StreamError> {
	if (context.closed) { stopOnClosedContext("gpuStreamBuffers"); }
	if (!context.hasMesh(id)) {
		return Result.err(context.issuedMesh(id) ? StreamError.StaleMesh : StreamError.ForeignMesh);
	}
	const index: int32 = id.index;
	if (!context.meshes[index].isStream()) { return Result.err(StreamError.NotAStream); }
	if (!context.streamOnGpu[index]) { return Result.err(StreamError.WrittenOnCpu); }
	if (context.meshes[index].isStale(contextGeneration())) {
		const _remade: int32 = try remakeStream(context, index);
	}
	return Result.ok({ instances: context.meshes[index].instanceBuffer, record: context.meshes[index].drawRecord });
}

// The layout `id` was made with; a stale or foreign id answers Particle, and the write refuses it.
export function streamLayout(context: DrawContext, id: MeshId): VertexLayout {
	return context.hasMesh(id) ? context.meshes[id.index].layout : VertexLayout.Particle;
}

// Draws the instances a compute pass writes into the stream this frame, as many as its record says;
// none when `shown` is false.
export function drawGpuStream(context: DrawContext, id: MeshId, shown: boolean): Result<int32, StreamError> {
	const _buffers: GpuStreamBuffers = try gpuStreamBuffers(context, id);
	const index: int32 = id.index;
	context.meshes[index].instanceCount = shown ? context.meshes[index].instanceCapacity : 0;
	context.meshes[index].writtenFrame = frameIndex();
	context.meshStorage[index] = VertexStorage.Immutable;
	return Result.ok(context.meshes[index].instanceCount);
}

function keepRows(context: DrawContext, index: int32, rows: Readonly<Span<float32>>): void {
	if (context.meshes[index].layout != VertexLayout.MeshInstances) { return; }
	let kept: Vec<float32> = [];
	for (const value of rows) { kept.push(value); }
	context.streamRows[index] = move kept;
	context.streamRevisions[index] = context.streamRevisions[index] + 1;
}

// Rows `first` to `first + count` of a MeshInstances stream from `rows`, the rest left as written:
// only those bytes are uploaded. One write a frame, whole or partial, as writeStream takes: the
// device refuses bytes rewritten in the frame that wrote them (webgpu/validate.ms). A stream from
// an older context is remade from its kept rows first.
export function writeStreamRows(
	context: DrawContext,
	id: MeshId,
	first: int32,
	rows: Readonly<Span<float32>>,
	count: int32,
): Result<int32, StreamError> {
	if (context.closed) { stopOnClosedContext("writeStreamRows"); }
	if (!context.hasMesh(id)) {
		return Result.err(context.issuedMesh(id) ? StreamError.StaleMesh : StreamError.ForeignMesh);
	}
	const index: int32 = id.index;
	if (context.meshes[index].layout != VertexLayout.MeshInstances) {
		return Result.err(StreamError.NotAStream);
	}
	const written: int32 = (context.streamRows[index].length as int32) / MESH_INSTANCE_STRIDE;
	if (first < 0 || count < 0 || first > written || count > written - first) {
		return Result.err(StreamError.OverCapacity);
	}
	const length: int32 = count * MESH_INSTANCE_STRIDE;
	if ((rows.length as int32) < length) { return Result.err(StreamError.ShortInstances); }
	if (context.meshes[index].isStale(contextGeneration())) {
		const _remade: int32 = try remakeStream(context, index);
	}
	if (count == 0) { return Result.ok(0); }
	const frame: uint32 = frameIndex();
	if (context.meshes[index].writtenFrame == frame) {
		return Result.err(StreamError.WrittenThisFrame);
	}
	const at: int32 = first * MESH_INSTANCE_STRIDE;
	const pending: boolean = context.meshStorage[index] == VertexStorage.Pending;
	if (!pending && !updateBufferRange(context.meshes[index].instanceBuffer, (at as int64) * 4,
		rows[0..length])) {
		return Result.err(StreamError.BufferRefused);
	}
	for (let i = 0; i < length; i++) { context.streamRows[index][at + i] = rows[i]; }
	context.streamRevisions[index] = context.streamRevisions[index] + 1;
	if (pending && !uploadKeptRows(context, index)) { return Result.err(StreamError.BufferRefused); }
	context.meshes[index].writtenFrame = frame;
	return Result.ok(count);
}

export function streamRevisionOf(this context: DrawContext, id: MeshId): int32 {
	return context.streamRevisions[id.index];
}

// How many meshes would come back on their own after a context loss.
export function rebuildableMeshes(this context: DrawContext): int32 {
	let count: int32 = 0;
	for (let i = 0; i < (context.meshes.length as int32); i++) {
		if (context.meshData[i].vertexCount() > 0) { count = count + 1; }
	}
	return count;
}

// How many meshes hold handles from an older GPU context, and re-uploading them: one walk,
// because a counting loop and a working loop that must agree is a defect that only bites when
// they drift.
function sweepStaleMeshes(context: DrawContext, generation: int32, upload: boolean): int32 {
	let count: int32 = 0;
	for (let i = 0; i < (context.meshes.length as int32); i++) {
		if (context.meshHolders[i] == 0 || !context.meshes[i].isStale(generation)) { continue; }
		if (!upload) {
			count = count + 1;
			continue;
		}
		if (context.meshes[i].isStream()) {
			if (remakeStream(context, i).ok) { count = count + 1; }
			continue;
		}
		if (uploadMesh(context, i).ok) { count = count + 1; }
	}
	return count;
}

export function staleMeshes(context: DrawContext, generation: int32): int32 {
	return sweepStaleMeshes(context, generation, false);
}

// Re-uploads every mesh whose handles are from an older GPU context, and answers how many came
// back. Called from the core's beginFrame on the frame that sees a new contextGeneration; a
// mesh uploaded on this generation already (addMeshData, the common case) is left alone. A
// mesh the driver refuses is left empty and stale, so it is retried on the next rebuild and is
// not counted here. Nothing on this path allocates: a MeshData parameter is passed by pointer,
// not copied, because the struct is over 24 bytes (CODE-STYLE §5, measured on 0.2.53).
export function rebuildMeshes(context: DrawContext): int32 {
	if (context.closed) { stopOnClosedContext("rebuildMeshes"); }
	return sweepStaleMeshes(context, contextGeneration(), true);
}

const VACANT_MESH: GpuMesh = {
	layout: VertexLayout.Lit,
	vertexBuffer: 0,
	instanceBuffer: 0,
	indexBuffer: 0,
	vertexCount: 0,
	indexCount: 0,
	instanceCount: 0,
	instanceCapacity: 0,
	generation: 0,
	writtenFrame: 0,
};

export function doom(context: DrawContext, buffer: uint32, generation: int32): void {
	if (buffer != 0) { context.doomed.push({ buffer: buffer, generation: generation }); }
}

// A caller's buffers (EXTERNAL_GENERATION) are not ours to destroy.
function doomBuffersOf(context: DrawContext, mesh: GpuMesh): void {
	if (mesh.generation == EXTERNAL_GENERATION || mesh.generation == 0) { return; }
	doom(context, mesh.vertexBuffer, mesh.generation);
	doom(context, mesh.indexBuffer, mesh.generation);
	doom(context, mesh.instanceBuffer, mesh.generation);
	doom(context, mesh.drawRecord, mesh.generation);
}

function freeMesh(context: DrawContext, index: int32): void {
	doomBuffersOf(context, context.meshes[index]);
	context.meshes[index] = VACANT_MESH;
	context.meshData[index] = MeshData.empty();
	context.meshHolders[index] = 0;
	context.meshStorage[index] = VertexStorage.Immutable;
	context.streamRows[index] = [];
	vacate(context.meshSlots, index);
}

// Another holder of `id`, as Heaps' `Primitive.incref`; answers how many hold it now.
export function retainMesh(context: DrawContext, id: MeshId): Result<int32, HandleError> {
	if (context.closed) { stopOnClosedContext("retainMesh"); }
	if (!context.hasMesh(id)) { return Result.err(context.meshRefusal(id)); }
	context.meshHolders[id.index] = context.meshHolders[id.index] + 1;
	return Result.ok(context.meshHolders[id.index]);
}

function letGoOfMesh(context: DrawContext, index: int32): int32 {
	const left: int32 = context.meshHolders[index] - 1;
	if (left > 0) {
		context.meshHolders[index] = left;
		return left;
	}
	freeMesh(context, index);
	return 0;
}

// One holder lets go, as `Primitive.decref`; at none the mesh is freed and `id` goes stale.
// Answers how many still hold it. A release that would take a pin is a caller releasing once
// too often, and is refused.
export function releaseMesh(context: DrawContext, id: MeshId): Result<int32, HandleError> {
	if (context.closed) { stopOnClosedContext("releaseMesh"); }
	if (!context.hasMesh(id)) { return Result.err(context.meshRefusal(id)); }
	if (context.meshHolders[id.index] == context.meshPins[id.index]) {
		return Result.err(HandleError.OnlyPinned);
	}
	return Result.ok(letGoOfMesh(context, id.index));
}

// A hold only its holder lets go (a mesh node's, a baked animation's), with unpinMesh.
export function pinMesh(context: DrawContext, id: MeshId): Result<int32, HandleError> {
	if (context.closed) { stopOnClosedContext("pinMesh"); }
	if (!context.hasMesh(id)) { return Result.err(context.meshRefusal(id)); }
	context.meshPins[id.index] = context.meshPins[id.index] + 1;
	context.meshHolders[id.index] = context.meshHolders[id.index] + 1;
	return Result.ok(context.meshHolders[id.index]);
}

export function unpinMesh(context: DrawContext, id: MeshId): Result<int32, HandleError> {
	if (context.closed) { stopOnClosedContext("unpinMesh"); }
	if (!context.hasMesh(id)) { return Result.err(context.meshRefusal(id)); }
	if (context.meshPins[id.index] == 0) { return Result.err(HandleError.NotPinned); }
	context.meshPins[id.index] = context.meshPins[id.index] - 1;
	return Result.ok(letGoOfMesh(context, id.index));
}

export function meshPinned(this context: DrawContext, id: MeshId): int32 {
	return context.hasMesh(id) ? context.meshPins[id.index] : 0;
}

export function materialPinned(this context: DrawContext, id: MaterialId): int32 {
	return context.hasMaterial(id) ? context.materialPins[id.index] : 0;
}

// Counts one more holder about to unpin `id`, and answers whether its pins still cover every one
// counted since the last clearMeshTally. A freed id counts nothing: whoever pinned it let go.
// Linear where a pairwise count would be quadratic in the holders checked.
export function tallyMeshPin(context: DrawContext, id: MeshId): boolean {
	if (context.closed) { stopOnClosedContext("tallyMeshPin"); }
	if (!context.issuedMesh(id)) {
		console.log("void3d: tallyMeshPin through a context that did not issue the mesh");
		unreachable;
	}
	if (!context.hasMesh(id)) { return true; }
	context.meshTally[id.index] = context.meshTally[id.index] + 1;
	return context.meshTally[id.index] <= context.meshPins[id.index];
}

export function clearMeshTally(context: DrawContext, id: MeshId): void {
	if (context.closed) { stopOnClosedContext("clearMeshTally"); }
	if (context.hasMesh(id)) { context.meshTally[id.index] = 0; }
}

function stopOnOwnError(error: UniformError): MaterialError {
	console.log(`void3d: addMaterial got ${error.toString()} from the uniform pool`);
	unreachable;
}

function uniformsError(error: UniformError): MaterialError {
	return match (error) {
		UniformError.Owned => MaterialError.SharedUniforms,
		UniformError.Foreign => MaterialError.ForeignUniforms,
		UniformError.Released => MaterialError.ReleasedUniforms,
		UniformError.PoolFull | UniformError.WrongLength => stopOnOwnError(error),
	};
}

// A block ownRange refuses is ownRange's to name.
function cutsAbove(this context: DrawContext, block: UniformBlock): boolean {
	if (block.length <= MATERIAL_ALPHA_KILL) { return false; }
	if (!context.uniforms.holds(block)) { return true; }
	return context.uniforms.values[block.offset + MATERIAL_ALPHA_KILL] > 0.0;
}

// A step count past 255, below 0 or between whole numbers is no count PbrMaterial can hold, and
// a large one stalls the GPU in the step loop.
function stepsFit(this context: DrawContext, block: UniformBlock): boolean {
	if (block.length <= PBR_PARALLAX_STEPS || !context.uniforms.holds(block)) { return true; }
	const steps: float32 = context.uniforms.values[block.offset + PBR_PARALLAX_STEPS];
	return steps >= 0.0 && steps <= 255.0 && Math.floor(steps) == steps;
}

const PREMULTIPLIED_OVER: RenderState = RenderState.defaults().withBlendMode(BlendMode.AlphaAdd);

function blendsPremultiplied(pass: RenderState): boolean {
	return pass.blendSource == PREMULTIPLIED_OVER.blendSource
		&& pass.blendDestination == PREMULTIPLIED_OVER.blendDestination
		&& pass.blendAlphaSource == PREMULTIPLIED_OVER.blendAlphaSource
		&& pass.blendAlphaDestination == PREMULTIPLIED_OVER.blendAlphaDestination
		&& pass.blendOperation == PREMULTIPLIED_OVER.blendOperation
		&& pass.blendAlphaOperation == PREMULTIPLIED_OVER.blendAlphaOperation;
}

export function slotBit(slot: int32): uint32 {
	return (1 as uint32) << (slot as uint32);
}

// A context texture the material names in `role`: not also a raw view or sampler at its slots,
// read there by the program, live in this context, and, for a colour role, of the program's
// alpha.
function textureFits(
	context: DrawContext,
	material: Material,
	role: int32,
): Result<int32, MaterialError> {
	const texture: TextureId = material.textureOf(role);
	const view: int32 = viewSlotOf(role);
	const sampler: int32 = samplerSlotOf(role);
	if (material.rawView(view) != 0 || (sampler >= 0 && material.rawSampler(sampler) != 0)) {
		return Result.err(MaterialError.TextureNamedTwice);
	}
	if ((textureSlotMask(material.program) & slotBit(view)) == 0) {
		return Result.err(MaterialError.TextureNotSampled);
	}
	if (!context.hasTexture(texture)) {
		const issued: boolean = context.issuedTexture(texture);
		return Result.err(issued ? MaterialError.StaleTexture : MaterialError.ForeignTexture);
	}
	const premultiplied: boolean =
		context.textureAlphas[texture.index] == TextureAlpha.Premultiplied;
	if (colorRole(role) && premultiplied != material.program.premultiplied) {
		return Result.err(
			premultiplied ? MaterialError.PremultipliedTexture : MaterialError.StraightTexture,
		);
	}
	return Result.ok(role);
}

// One live context texture per texture the family's segments add, and one for each sampler they
// add to read with; none without a family.
function appTexturesFit(context: DrawContext, material: Material): Result<int32, MaterialError> {
	const given: int32 = material.appTextures.length as int32;
	const added: int32 = material.appFamily == 0 ? 0 : familyOf(material.appFamily).textureCount();
	const samplers: int32 = material.appFamily == 0 ? 0 : familyOf(material.appFamily).samplerCount();
	if (given != added || samplers > given) { return Result.err(MaterialError.AppTextureCount); }
	for (const texture of material.appTextures) {
		if (!context.hasTexture(texture)) {
			const issued: boolean = context.issuedTexture(texture);
			return Result.err(issued ? MaterialError.StaleTexture : MaterialError.ForeignTexture);
		}
	}
	return Result.ok(given);
}

// The material takes its uniform range with it: the range returns to the pool when the material
// is freed, so one range under two materials is refused. It pins its textures until it is
// freed, as a Bevy material holds its images' strong handles.
export function addMaterial(
	context: DrawContext,
	material: Material,
): Result<MaterialId, MaterialError> {
	if (context.closed) { stopOnClosedContext("addMaterial"); }
	if (!declares(material.program)) { return Result.err(MaterialError.UndeclaredProgram); }
	for (let role = 0; role < MATERIAL_TEXTURE_ROLES; role++) {
		if (!material.textureOf(role).isTexture()) { continue; }
		const fits: Result<int32, MaterialError> = textureFits(context, material, role);
		if (!fits.ok) { return Result.err(fits.error); }
	}
	const appTextures: Result<int32, MaterialError> = appTexturesFit(context, material);
	if (!appTextures.ok) { return Result.err(appTextures.error); }
	if (material.program.premultiplied && !blendsPremultiplied(material.pass)) {
		return Result.err(MaterialError.StraightBlend);
	}
	const fixedCut: boolean = material.program.program == Program.Billboard ||
		material.program.program == Program.Particle ||
		material.program.program == Program.ParticleVisual;
	if (material.program.cutout && !fixedCut && !context.cutsAbove(material.uniforms)) {
		return Result.err(MaterialError.NoAlphaKill);
	}
	if (material.program.parallax && !context.stepsFit(material.uniforms)) {
		return Result.err(MaterialError.BadParallaxSteps);
	}
	if (isDecalPhase(material.phase) &&
		(material.pass.depthWrite || material.pass.depthTest != Compare.Always)) {
		return Result.err(MaterialError.DecalDepth);
	}
	if (material.program.program == Program.Decal && !isDecalPhase(material.phase)) {
		return Result.err(MaterialError.DecalPhase);
	}
	const owned: Result<int32, UniformError> = ownRange(context.uniforms, material.uniforms);
	if (!owned.ok) {
		return Result.err(uniformsError(owned.error));
	}
	const index: int32 = claim(context.materialSlots);
	if (index == (context.materials.length as int32)) {
		context.materials.push(material);
		context.materialHolders.push(1);
		context.materialPins.push(0);
		context.materialTally.push(0);
		context.materialBlocks.push(material.uniforms);
		for (let role = 0; role < MATERIAL_TEXTURE_ROLES; role++) {
			context.materialTextures.push(material.textureOf(role));
		}
		context.materialAppTextures.push(material.appTextures);
	} else {
		context.materials[index] = material;
		context.materialHolders[index] = 1;
		context.materialPins[index] = 0;
		context.materialTally[index] = 0;
		context.materialBlocks[index] = material.uniforms;
		for (let role = 0; role < MATERIAL_TEXTURE_ROLES; role++) {
			context.materialTextures[index * MATERIAL_TEXTURE_ROLES + role] =
				material.textureOf(role);
		}
		context.materialAppTextures[index] = material.appTextures;
	}
	for (let role = 0; role < MATERIAL_TEXTURE_ROLES; role++) {
		if (!material.textureOf(role).isTexture()) { continue; }
		let texture: int32 = material.textureOf(role).index;
		context.texturePins[texture] = context.texturePins[texture] + 1;
		context.textureHolders[texture] = context.textureHolders[texture] + 1;
	}
	for (const held of material.appTextures) {
		context.texturePins[held.index] = context.texturePins[held.index] + 1;
		context.textureHolders[held.index] = context.textureHolders[held.index] + 1;
	}
	return Result.ok({
		store: context.serial,
		index: index,
		generation: context.materialSlots.generations[index],
	});
}

// Whether `id`'s `uniforms` still names the range it was added with; beginFrame refuses a
// material that does not.
export function keepsItsUniforms(this context: DrawContext, id: MaterialId): boolean {
	return context.materials[id.index].uniforms == context.materialBlocks[id.index];
}

export function keepsItsTexture(this context: DrawContext, id: MaterialId): boolean {
	const material: Borrow<Material> = context.materials[id.index];
	for (let role = 0; role < MATERIAL_TEXTURE_ROLES; role++) {
		const held: TextureId = context.materialTextures[id.index * MATERIAL_TEXTURE_ROLES + role];
		if (material.textureOf(role) != held) { return false; }
	}
	return material.appTextures == context.materialAppTextures[id.index];
}

export function retainMaterial(
	context: DrawContext,
	id: MaterialId,
): Result<int32, HandleError> {
	if (context.closed) { stopOnClosedContext("retainMaterial"); }
	if (!context.hasMaterial(id)) { return Result.err(context.materialRefusal(id)); }
	context.materialHolders[id.index] = context.materialHolders[id.index] + 1;
	return Result.ok(context.materialHolders[id.index]);
}

function letGoOfMaterial(context: DrawContext, index: int32): int32 {
	const left: int32 = context.materialHolders[index] - 1;
	if (left > 0) {
		context.materialHolders[index] = left;
		return left;
	}
	const disowned: Result<int32, UniformError> =
		disownRange(context.uniforms, context.materialBlocks[index]);
	if (!disowned.ok) { unreachable; }
	for (let role = 0; role < MATERIAL_TEXTURE_ROLES; role++) {
		const at: int32 = index * MATERIAL_TEXTURE_ROLES + role;
		let held: TextureId = context.materialTextures[at];
		if (held.isTexture()) {
			if (!context.hasTexture(held)) { unreachable; }
			context.texturePins[held.index] = context.texturePins[held.index] - 1;
			let _left: int32 = letGoOfTexture(context, held.index);
		}
		context.materialTextures[at] = NO_TEXTURE;
	}
	for (const held of context.materialAppTextures[index]) {
		if (!context.hasTexture(held)) { unreachable; }
		context.texturePins[held.index] = context.texturePins[held.index] - 1;
		let _left: int32 = letGoOfTexture(context, held.index);
	}
	context.materialAppTextures[index] = [];
	context.materials[index].appTextures = [];
	context.materials[index].uniforms = NO_UNIFORMS;
	context.materials[index].texture = NO_TEXTURE;
	context.materials[index].backTexture = NO_TEXTURE;
	context.materials[index].dissolveTexture = NO_TEXTURE;
	context.materials[index].emissiveTexture = NO_TEXTURE;
	context.materials[index].normalTexture = NO_TEXTURE;
	context.materials[index].metalRoughTexture = NO_TEXTURE;
	context.materials[index].occlusionTexture = NO_TEXTURE;
	context.materialBlocks[index] = NO_UNIFORMS;
	context.materialHolders[index] = 0;
	vacate(context.materialSlots, index);
	return 0;
}

export function releaseMaterial(
	context: DrawContext,
	id: MaterialId,
): Result<int32, HandleError> {
	if (context.closed) { stopOnClosedContext("releaseMaterial"); }
	if (!context.hasMaterial(id)) { return Result.err(context.materialRefusal(id)); }
	if (context.materialHolders[id.index] == context.materialPins[id.index]) {
		return Result.err(HandleError.OnlyPinned);
	}
	return Result.ok(letGoOfMaterial(context, id.index));
}

export function pinMaterial(
	context: DrawContext,
	id: MaterialId,
): Result<int32, HandleError> {
	if (context.closed) { stopOnClosedContext("pinMaterial"); }
	if (!context.hasMaterial(id)) { return Result.err(context.materialRefusal(id)); }
	context.materialPins[id.index] = context.materialPins[id.index] + 1;
	context.materialHolders[id.index] = context.materialHolders[id.index] + 1;
	return Result.ok(context.materialHolders[id.index]);
}

export function unpinMaterial(
	context: DrawContext,
	id: MaterialId,
): Result<int32, HandleError> {
	if (context.closed) { stopOnClosedContext("unpinMaterial"); }
	if (!context.hasMaterial(id)) { return Result.err(context.materialRefusal(id)); }
	if (context.materialPins[id.index] == 0) { return Result.err(HandleError.NotPinned); }
	context.materialPins[id.index] = context.materialPins[id.index] - 1;
	return Result.ok(letGoOfMaterial(context, id.index));
}

export function tallyMaterialPin(context: DrawContext, id: MaterialId): boolean {
	if (context.closed) { stopOnClosedContext("tallyMaterialPin"); }
	if (!context.issuedMaterial(id)) {
		console.log("void3d: tallyMaterialPin through a context that did not issue the material");
		unreachable;
	}
	if (!context.hasMaterial(id)) { return true; }
	context.materialTally[id.index] = context.materialTally[id.index] + 1;
	return context.materialTally[id.index] <= context.materialPins[id.index];
}

export function clearMaterialTally(context: DrawContext, id: MaterialId): void {
	if (context.closed) { stopOnClosedContext("clearMaterialTally"); }
	if (context.hasMaterial(id)) { context.materialTally[id.index] = 0; }
}

const SAMPLER_SETTINGS: int32 = 6;

export function samplerSlot(filter: FilterMode, wrap: Wrap): int32 {
	let row: int32 = match (filter) {
		FilterMode.Nearest => 0,
		FilterMode.Linear => 3,
	};
	let column: int32 = match (wrap) {
		Wrap.Clamp => 0,
		Wrap.Repeat => 1,
		Wrap.Mirror => 2,
	};
	return row + column;
}

// Heaps' DirectXDriver shares one sampler state per setting (`samplerStates`), as PipelineCache
// shares a pipeline per key, and like it the cache belongs to one GPU context.
function refreshSamplers(context: DrawContext): void {
	let generation: int32 = contextGeneration();
	if (context.samplerGeneration != generation) {
		for (let i = 0; i < SAMPLER_SETTINGS; i++) { context.samplers[i] = 0; }
		while ((context.mipSamplers.length as int32) > 0) { context.mipSamplers.pop(); }
		context.samplerGeneration = generation;
	}
}

function samplerFor(context: DrawContext, filter: FilterMode, wrap: Wrap): uint32 {
	refreshSamplers(context);
	let at: int32 = samplerSlot(filter, wrap);
	if (context.samplers[at] == 0) { context.samplers[at] = makeSampler(filter, wrap); }
	return context.samplers[at];
}

export function linearClampSampler(this context: DrawContext): uint32 {
	return samplerFor(context, FilterMode.Linear, Wrap.Clamp);
}

// One sampler per distinct sampling, shared as the six above are; 0 when the door refuses it.
function mipSamplerFor(context: DrawContext, sampling: TextureSampler2D): uint32 {
	refreshSamplers(context);
	for (const entry of context.mipSamplers) {
		if (entry.sampling.sameSampling(sampling)) { return entry.id; }
	}
	const call: SamplerCall = sampling.doorCall();
	const id: uint32 = makeSamplerEx(
		call.minFilter, call.magFilter, call.mipFilter, call.wrapU, call.wrapV,
		call.minLod, call.maxLod, call.maxAnisotropy,
	);
	if (id != 0) { context.mipSamplers.push({ sampling: sampling, id: id }); }
	return id;
}

function hasMips(this context: DrawContext, index: int32): boolean {
	return index < (context.textureMips.length as int32) &&
		(context.textureMips[index].levels.length as int32) > 0;
}

function samplerAt(context: DrawContext, index: int32): uint32 {
	if (context.hasMips(index)) {
		return mipSamplerFor(context, context.textureMips[index].sampler);
	}
	const data: TextureData = context.textureData[index];
	const minFilter: FilterMode = data.minFilter ?? data.filter;
	const wrapV: Wrap = data.wrapV ?? data.wrap;
	if (data.mipFilter == TextureMipFilter.None && minFilter == data.filter && wrapV == data.wrap) {
		return samplerFor(context, data.filter, data.wrap);
	}
	if (data.mipFilter == TextureMipFilter.None) {
		return mipSamplerFor(context, {
			...TextureSampler2D.unmipped(data.filter, data.wrap), minFilter: minFilter, wrapV: wrapV,
		});
	}
	return mipSamplerFor(context, {
		...TextureSampler2D.unmipped(data.filter, data.wrap),
		minFilter: minFilter,
		wrapV: wrapV,
		mipFilter: data.mipFilter,
		maxLod: (MAX_TEXTURE_MIP_LEVELS - 1) as float32,
	});
}

function uploadPixels(
	context: DrawContext,
	index: int32,
	owner: Texture,
): Result<int32, TextureError> {
	if (context.hasMips(index)) {
		return owner.uploadMips(
			context.textureMips[index].pixels,
			context.textureMips[index].levels.length as int32,
		);
	}
	const data: TextureData = context.textureData[index];
	if (data.mipFilter == TextureMipFilter.None || mipLevelCount(data.width, data.height) == 1) {
		return owner.upload(data.pixels);
	}
	const uploaded = owner.uploadBase(data.pixels);
	if (uploaded.ok) { context.undrawnMips.push(index); }
	return uploaded;
}

function imageAt(context: DrawContext, index: int32): ImageEntry | null {
	return index < (context.textureImages.length as int32) ? context.textureImages[index] : null;
}

const VACANT_TEXTURE: GpuTexture = { texture: null, sampler: 0, samplerGeneration: 0 };

function doomOwner(context: DrawContext, owner: Texture): void {
	const handles: DetachedHandles = owner.detach();
	if (handles.image != 0 || handles.view != 0) {
		context.doomedTextures.push({
			image: handles.image,
			view: handles.view,
			generation: handles.generation,
		});
	}
}

function uploadError(error: TextureError): TextureUploadError {
	return match (error) {
		TextureError.BadSize => TextureUploadError.BadSize,
		TextureError.ImageRefused => TextureUploadError.ImageRefused,
		TextureError.ViewRefused => TextureUploadError.ViewRefused,
		TextureError.FormatNotSupported => TextureUploadError.FormatNotSupported,
	};
}

function uploadTexture(context: DrawContext, index: int32): Result<int32, TextureUploadError> {
	const sampler: uint32 = samplerAt(context, index);
	if (sampler == 0) { return Result.err(TextureUploadError.SamplerRefused); }
	const owner: Texture = Texture.create(
		context.textureData[index].width,
		context.textureData[index].height,
		null,
	);
	const uploaded: Result<int32, TextureError> = uploadPixels(context, index, owner);
	if (!uploaded.ok) {
		owner.close();
		return Result.err(uploadError(uploaded.error));
	}
	context.textures[index] = {
		texture: owner,
		sampler: sampler,
		samplerGeneration: contextGeneration(),
	};
	return Result.ok(index);
}

function freeTexture(context: DrawContext, index: int32): void {
	const image: ImageEntry | null = imageAt(context, index);
	const owner: Texture | null = context.textures[index].texture;
	if (owner !== null && image === null) { doomOwner(context, owner); }
	context.textures[index] = VACANT_TEXTURE;
	context.textureData[index] = TextureData.empty();
	if (index < (context.textureMips.length as int32)) {
		context.textureMips[index] = noMips();
	}
	context.textureHolders[index] = 0;
	context.texturePins[index] = 0;
	context.textureTargets[index] = null;
	context.textureAlphas[index] = TextureAlpha.Straight;
	if (image !== null) {
		context.textureImages[index] = null;
		context.doomedImages.push(image);
	}
	vacate(context.textureSlots, index);
}

// Holds `data`'s pixels by reference (a shared `uint32[]`, CODE-STYLE §5) while the texture lives,
// so a rebuild uploads them again; the caller does not write them afterwards. The caller holds the
// texture once. A refused upload frees the slot, as addMeshData does.
export function addTexture(
	context: DrawContext,
	data: TextureData,
): Result<TextureId, TextureUploadError> {
	if (context.closed) { stopOnClosedContext("addTexture"); }
	if (!data.isWellFormed()) { return Result.err(TextureUploadError.BadSize); }
	let index: int32 = claimTexture(context, data, null, TextureAlpha.Straight);
	let uploaded: Result<int32, TextureUploadError> = uploadTexture(context, index);
	if (!uploaded.ok) {
		freeTexture(context, index);
		return Result.err(uploaded.error);
	}
	return Result.ok(context.issuedTextureAt(index));
}

// A texture of a ready image entry (assets/imageLoad.ms), holding the entry until the texture's
// last holder lets go, so a rebuild copies the same image again. While the entry is Pending, what
// samples the texture draws nothing (Bevy RetryNextUpdate, render_asset.rs:22; Babylon
// mesh.pure.ts:4023), and takeArrivedImages gives it its pixels; so it does for a Ready one added
// before there is a device. A Failed entry is refused by name.
// The same image with the same sampling is the same texture, held once more.
export function addImageTexture(
	context: DrawContext,
	entry: ImageEntry,
	filter: FilterMode,
	wrap: Wrap,
	mipFilter: TextureMipFilter = TextureMipFilter.None,
	dataTexels: boolean = false,
	failedDrawsNothing: boolean = false,
	minFilter: FilterMode | null = null,
	wrapV: Wrap | null = null,
): Result<TextureId, TextureUploadError> {
	if (context.closed) { stopOnClosedContext("addImageTexture"); }
	const state: LoadState = entry.loadState();
	if (state == LoadState.Failed && !failedDrawsNothing) { return Result.err(TextureUploadError.ImageFailed); }
	const settings: TextureData = {
		pixels: [], width: 0, height: 0, filter: filter, minFilter: minFilter, wrap: wrap, wrapV: wrapV,
		mipFilter: mipFilter, dataTexels: dataTexels,
	};
	const shared: int32 = sharedImageSlot(context, entry, settings);
	if (shared >= 0) {
		context.textureHolders[shared] = context.textureHolders[shared] + 1;
		return Result.ok(context.issuedTextureAt(shared));
	}
	const index: int32 = claimTexture(context, settings, null, TextureAlpha.Straight);
	while ((context.textureImages.length as int32) <= index) { context.textureImages.push(null); }
	context.textureImages[index] = entry.holdImage();
	when (hcr || voidLiveAssets) { entry.whenReloaded((): void => { awaitImageAgain(context, index, entry); }); }
	if (state != LoadState.Ready || !hasDevice()) {
		context.awaitedImages.push(index);
		return Result.ok(context.issuedTextureAt(index));
	}
	const taken: Result<boolean, TextureUploadError> = takeImage(context, index, entry);
	if (!taken.ok) {
		freeTexture(context, index);
		return Result.err(taken.error);
	}
	if (!taken.value) { context.awaitedImages.push(index); }
	return Result.ok(context.issuedTextureAt(index));
}

when (hcr || voidLiveAssets) {
	import { whenReloaded } from "../loader/live";

	// Empties the slot, so takeArrivedImages gives it the entry's new image.
	function awaitImageAgain(context: DrawContext, index: int32, entry: ImageEntry): void {
		if (context.closed || imageAt(context, index) !== entry) { return; }
		context.textures[index] = VACANT_TEXTURE;
		if (!context.awaitedImages.includes(index)) { context.awaitedImages.push(index); }
	}
}

// Gives the slot the texture of a ready entry; false while the entry loads its file again, after which
// takeArrivedImages asks once more.
function takeImage(context: DrawContext, index: int32, image: ImageEntry): Result<boolean, TextureUploadError> {
	const size: TextureSize = sizeOnDevice(image.width, image.height);
	context.textureData[index].width = size.width;
	context.textureData[index].height = size.height;
	const data: TextureData = context.textureData[index];
	const sampler: uint32 = samplerAt(context, index);
	if (sampler == 0) { return Result.err(TextureUploadError.SamplerRefused); }
	const levels: ImageLevels = data.mipFilter == TextureMipFilter.None || mipLevelCount(size.width, size.height) == 1
		? (data.dataTexels ? ImageLevels.Linear : ImageLevels.One)
		: data.dataTexels ? ImageLevels.Data : ImageLevels.Colours;
	const drawn: Result<Texture | null, TextureError> = textureOf(image, levels);
	if (!drawn.ok) { return Result.err(uploadError(drawn.error)); }
	const texture: Texture | null = drawn.value;
	if (texture === null) { return Result.ok(false); }
	context.textures[index] = { texture: texture, sampler: sampler, samplerGeneration: contextGeneration() };
	if (texture.levelsUndrawn) { context.undrawnMips.push(index); }
	return Result.ok(true);
}

// The slot already drawing `entry` with this sampling, or -1: one GPU image per image and sampling
// (Babylon baseTexture.pure.ts:654-690), counted by its holders.
function sharedImageSlot(context: DrawContext, entry: ImageEntry, settings: TextureData): int32 {
	for (let i = 0; i < (context.textureImages.length as int32); i++) {
		const image: ImageEntry | null = context.textureImages[i];
		if (image === null || image !== entry) { continue; }
		const data: TextureData = context.textureData[i];
		if (data.filter == settings.filter && data.minFilter == settings.minFilter && data.wrap == settings.wrap &&
			data.wrapV == settings.wrapV && data.mipFilter == settings.mipFilter && data.dataTexels == settings.dataTexels) {
			return i;
		}
	}
	return -1;
}

// The image slot `index` still waits for. A slot freed since, or claimed again, waits for none.
function awaitedImage(context: DrawContext, index: int32): ImageEntry | null {
	return context.textures[index].texture === null ? imageAt(context, index) : null;
}

// Whether takeArrivedImages has something to do, so a host that skips unchanged frames draws one.
export function imagesArrived(context: DrawContext): boolean {
	return context.awaitedImages.some((index: int32): boolean => {
		const image: ImageEntry | null = awaitedImage(context, index);
		return image !== null && image.loadState() != LoadState.Pending && !image.returning;
	});
}

// Uploads the images that arrived since the last call. One that failed is reported once, and what
// samples it keeps drawing nothing.
export function takeArrivedImages(context: DrawContext): void {
	if (context.awaitedImages.length == 0) { return; }
	const waiting: int32[] = [];
	for (const index of context.awaitedImages) {
		const image: ImageEntry | null = awaitedImage(context, index);
		if (image === null) { continue; }
		const state: LoadState = image.loadState();
		if (state == LoadState.Pending || image.returning) { waiting.push(index); continue; }
		if (state == LoadState.Failed) {
			console.error(`void3d: ${image.url} did not load (${image.error}); what samples it draws nothing`);
			continue;
		}
		const taken: Result<boolean, TextureUploadError> = takeImage(context, index, image);
		if (!taken.ok) {
			console.error(`void3d: ${image.url} did not upload (${taken.error.toString()}); what samples it draws nothing`);
		} else if (!taken.value) {
			waiting.push(index);
		}
	}
	context.awaitedImages = waiting;
}

function noMips(): TextureMipData {
	return {
		levels: [],
		pixels: [],
		sampler: TextureSampler2D.unmipped(FilterMode.Linear, Wrap.Clamp),
	};
}

// A texture with an explicit mip chain and its own sampler (Heaps' `mipMap`, `filter`, `wrap`,
// `anisotropicMaxLevel`). Takes a copy of `mips`; the same upload and rebuild as `addTexture`,
// from the chain. An anisotropic sampler is refused on a backend that cannot promise it.
export function addTextureMip(
	context: DrawContext,
	mips: TextureMipData,
): Result<TextureId, TextureUploadError> {
	if (context.closed) { stopOnClosedContext("addTextureMip"); }
	const levels: int32 = mips.levels.length as int32;
	if (levels < 1) { return Result.err(TextureUploadError.BadSize); }
	const admitted: Result<void, TextureSamplerError> =
		mips.sampler.admitFor(levels, anisotropyPortable());
	if (!admitted.ok) {
		return Result.err(admitted.error == TextureSamplerError.AnisotropyNeedsCapability
			? TextureUploadError.AnisotropyUnavailable
			: TextureUploadError.SamplerRefused);
	}
	const base: TextureData = {
		pixels: [],
		width: mips.levels[0].width,
		height: mips.levels[0].height,
		filter: mips.sampler.minFilter,
		wrap: mips.sampler.wrapU,
	};
	const index: int32 = claimTexture(context, base, null, TextureAlpha.Straight);
	while ((context.textureMips.length as int32) <= index) { context.textureMips.push(noMips()); }
	context.textureMips[index] = mips;
	const uploaded: Result<int32, TextureUploadError> = uploadTexture(context, index);
	if (!uploaded.ok) {
		freeTexture(context, index);
		return Result.err(uploaded.error);
	}
	return Result.ok(context.issuedTextureAt(index));
}

function claimTexture(
	context: DrawContext,
	data: TextureData,
	target: RenderTarget | null,
	alpha: TextureAlpha,
): int32 {
	let index: int32 = claim(context.textureSlots);
	if (index == (context.textures.length as int32)) {
		context.textures.push(VACANT_TEXTURE);
		context.textureData.push(data);
		context.textureHolders.push(1);
		context.texturePins.push(0);
		context.textureTargets.push(target);
		context.textureAlphas.push(alpha);
	} else {
		context.textures[index] = VACANT_TEXTURE;
		context.textureData[index] = data;
		context.textureHolders[index] = 1;
		context.texturePins[index] = 0;
		context.textureTargets[index] = target;
		context.textureAlphas[index] = alpha;
	}
	return index;
}

function issuedTextureAt(this context: DrawContext, index: int32): TextureId {
	return {
		store: context.serial,
		index: index,
		generation: context.textureSlots.generations[index],
	};
}

// Heaps' Target-flagged texture (h3d/mat/Texture.hx:257), sampled like any other.
export function addTargetTexture(
	context: DrawContext,
	target: RenderTarget,
	filter: FilterMode,
	wrap: Wrap,
	alpha: TextureAlpha,
	mipFilter: TextureMipFilter = TextureMipFilter.None,
): Result<TextureId, TextureUploadError> {
	if (context.closed) { stopOnClosedContext("addTargetTexture"); }
	if (target.isClosed()) {
		console.log("void3d: addTargetTexture on a render target that was closed");
		unreachable;
	}
	if (!target.sampled) { return Result.err(TextureUploadError.TargetNotSampled); }
	if (target.image == 0 || target.generation != contextGeneration()) {
		return Result.err(TextureUploadError.TargetNotAllocated);
	}
	const settings: TextureData = {
		...TextureData.empty(), filter: filter, wrap: wrap, mipFilter: mipFilter,
	};
	const index: int32 = claimTexture(context, settings, target, alpha);
	const sampler: uint32 = samplerAt(context, index);
	if (sampler == 0) {
		freeTexture(context, index);
		return Result.err(TextureUploadError.SamplerRefused);
	}
	context.textures[index] = {
		texture: null,
		sampler: sampler,
		samplerGeneration: contextGeneration(),
	};
	return Result.ok(context.issuedTextureAt(index));
}

export function hasTexture(this context: DrawContext, id: TextureId): boolean {
	if (context.closed || !context.issuedTexture(id)) { return false; }
	return context.textureSlots.isCurrent(id.index, id.generation);
}

export function liveTextures(this context: DrawContext): int32 {
	return context.textureSlots.liveCount();
}

export function texturePinned(this context: DrawContext, id: TextureId): int32 {
	return context.hasTexture(id) ? context.texturePins[id.index] : 0;
}

export function retainTexture(
	context: DrawContext,
	id: TextureId,
): Result<int32, HandleError> {
	if (context.closed) { stopOnClosedContext("retainTexture"); }
	if (!context.hasTexture(id)) { return Result.err(context.textureRefusal(id)); }
	context.textureHolders[id.index] = context.textureHolders[id.index] + 1;
	return Result.ok(context.textureHolders[id.index]);
}

function letGoOfTexture(context: DrawContext, index: int32): int32 {
	let left: int32 = context.textureHolders[index] - 1;
	if (left > 0) {
		context.textureHolders[index] = left;
		return left;
	}
	freeTexture(context, index);
	return 0;
}

export function releaseTexture(
	context: DrawContext,
	id: TextureId,
): Result<int32, HandleError> {
	if (context.closed) { stopOnClosedContext("releaseTexture"); }
	if (!context.hasTexture(id)) { return Result.err(context.textureRefusal(id)); }
	if (context.textureHolders[id.index] == context.texturePins[id.index]) {
		return Result.err(HandleError.OnlyPinned);
	}
	return Result.ok(letGoOfTexture(context, id.index));
}

// Remakes every texture whose image or sampler is from an older GPU context, and answers how
// many came back. The image goes back through the owner's own upload, which Heaps' `realloc`
// does (h3d/mat/Texture.hx:166-168), but here where a refusal is tolerated: asView would stop on
// it. A refused one is left without a view, so it is retried on the next rebuild and its
// materials draw nothing meanwhile (drawItem).
export function rebuildTextures(context: DrawContext): int32 {
	if (context.closed) { stopOnClosedContext("rebuildTextures"); }
	let generation: int32 = contextGeneration();
	let count: int32 = 0;
	for (let i = 0; i < (context.textures.length as int32); i++) {
		if (context.textureHolders[i] == 0) { continue; }
		const owner: Texture | null = context.textures[i].texture;
		if (owner === null && context.textureTargets[i] === null) { continue; }
		const imageStale: boolean = owner !== null && owner.generation != generation;
		if (context.textures[i].samplerGeneration == generation && !imageStale) { continue; }
		const image: ImageEntry | null = imageAt(context, i);
		if (image !== null) {
			context.textures[i] = VACANT_TEXTURE;
			const taken: Result<boolean, TextureUploadError> = takeImage(context, i, image);
			if (taken.ok && taken.value) { count = count + 1; } else { context.awaitedImages.push(i); }
			continue;
		}
		if (context.textures[i].samplerGeneration != generation) {
			const sampler: uint32 = samplerAt(context, i);
			if (sampler == 0) {
				if (owner !== null) { context.textures[i].sampler = 0; }
				continue;
			}
			context.textures[i].sampler = sampler;
			context.textures[i].samplerGeneration = generation;
		}
		if (owner !== null && imageStale) {
			if (!uploadPixels(context, i, owner).ok) { continue; }
		}
		count = count + 1;
	}
	return count;
}

// Godot e7cfa29 get_default_texture_id (renderer_rd/storage_rd/material_storage.cpp:1077): a
// sampler no texture is set for reads white, and a normal map's reads the flat normal.
export function makeTextureStandIns(context: DrawContext): void {
	if (context.closed) { stopOnClosedContext("makeTextureStandIns"); }
	const generation: int32 = contextGeneration();
	if (context.standIns.generation == generation) { return; }
	const whiteTexel: uint32[] = [0xFFFFFFFF];
	const flatNormalTexel: uint32[] = [0xFFFF8080];
	const white: uint32 = makeImage(whiteTexel, 1, 1);
	const flatNormal: uint32 = makeImage(flatNormalTexel, 1, 1);
	const made: TextureStandIns = {
		white: white,
		whiteView: makeTextureView(white),
		flatNormal: flatNormal,
		flatNormalView: makeTextureView(flatNormal),
		sampler: samplerFor(context, FilterMode.Linear, Wrap.Clamp),
		generation: generation,
	};
	if (made.whiteView == 0 || made.flatNormalView == 0 || made.sampler == 0) {
		console.log("void3d: the GPU refused the 1x1 texels a material without a texture reads");
		unreachable;
	}
	context.standIns = made;
}

function closeStandIns(context: DrawContext): void {
	if (context.standIns.generation == contextGeneration()) {
		destroyView(context.standIns.whiteView);
		destroyView(context.standIns.flatNormalView);
		destroyImage(context.standIns.white);
		destroyImage(context.standIns.flatNormal);
	}
	context.standIns = NO_STAND_INS;
}

export function standInViewOf(this context: DrawContext, role: int32): uint32 {
	return role == NORMAL_TEXTURE_ROLE ? context.standIns.flatNormalView : context.standIns.whiteView;
}

// Destroys the doomed buffers, images and views of GPU context `generation` and drops the rest:
// one of an older context died with it, and its handle may name an object of the new one
// (docs/VOID3D.md, Android lifecycle).
export function buryDoomed(context: DrawContext, generation: int32): int32 {
	if (context.closed) { stopOnClosedContext("buryDoomed"); }
	let destroyed: int32 = 0;
	for (const doomed of context.doomed) {
		if (doomed.generation != generation) { continue; }
		destroyBuffer(doomed.buffer);
		destroyed = destroyed + 1;
	}
	while ((context.doomed.length as int32) > 0) { context.doomed.pop(); }
	for (const doomed of context.doomedTextures) {
		if (doomed.generation != generation) { continue; }
		destroyView(doomed.view);
		destroyImage(doomed.image);
		destroyed = destroyed + 1;
	}
	while ((context.doomedTextures.length as int32) > 0) { context.doomedTextures.pop(); }
	for (const image of context.doomedImages) { image.releaseImage(); }
	while ((context.doomedImages.length as int32) > 0) { context.doomedImages.pop(); }
	return destroyed;
}

export function reserveUniforms(
	context: DrawContext,
	slot: int32,
	length: int32,
): Result<UniformBlock, UniformError> {
	if (context.closed) { stopOnClosedContext("reserveUniforms"); }
	return reserveRange(context.uniforms, slot, length);
}

// Once released, `block` is refused wherever it is written, and its range goes to the next
// reserve of the same length. A material's range goes with the material, never before it
// (UniformError.Owned).
export function releaseUniforms(
	context: DrawContext,
	block: UniformBlock,
): Result<int32, UniformError> {
	if (context.closed) { stopOnClosedContext("releaseUniforms"); }
	return releaseRange(context.uniforms, block);
}

export function writeUniforms(
	context: DrawContext,
	block: UniformBlock,
	values: Readonly<Span<float32>>,
): Result<int32, UniformError> {
	if (context.closed) { stopOnClosedContext("writeUniforms"); }
	return writeRange(context.uniforms, block, values);
}

export function reserveBlock<T>(
	context: DrawContext,
	slot: int32,
): Result<TypedBlock<T>, UniformError> {
	if (context.closed) { stopOnClosedContext("reserveBlock"); }
	return reserveTypedBlock<T>(context.uniforms, slot);
}

export function releaseBlock<T>(
	context: DrawContext,
	handle: TypedBlock<T>,
): Result<int32, UniformError> {
	if (context.closed) { stopOnClosedContext("releaseBlock"); }
	return releaseRange(context.uniforms, handle.block);
}

export function writeBlock<T>(
	context: DrawContext,
	handle: TypedBlock<T>,
	value: T,
): Result<int32, UniformError> {
	if (context.closed) { stopOnClosedContext("writeBlock"); }
	return writeTypedBlock<T>(context.uniforms, handle, value);
}

function applyRange(this context: DrawContext, block: UniformBlock, declared: int32): void {
	applyUniforms(block.slot, context.uniforms.values[block.offset..block.offset + declared]);
}

// What the last apply to a slot was, as the door numbered it and as the pool stood: the block,
// the floats of it applied, and the pool's write count. The record is the module's, like the
// door's bound state: any context's apply replaces it.
export struct SlotApply { block: UniformBlock; declared: int32; stamp: int32; writes: int64; }

export function stillBound(
	this last: SlotApply,
	block: UniformBlock,
	declared: int32,
	stamp: int32,
	writes: int64,
): boolean {
	return stamp != 0 && stamp == last.stamp && last.block == block && last.declared == declared &&
		last.writes == writes;
}

let slotApplies: Vec<SlotApply> = [];

// A block's first `declared` floats are applied once for as long as the door keeps the pipeline:
// while the slot's stamp is the one its apply got, the block and its length are the same and no
// pool write came since, they are still bound. A pass-wide global applies all of its block, a
// material's block the head its program reads.
function applyOnce(this context: DrawContext, block: UniformBlock, declared: int32): void {
	while ((slotApplies.length as int32) < UNIFORM_SLOTS) {
		slotApplies.push({ block: NO_UNIFORMS, declared: 0, stamp: 0, writes: 0 });
	}
	const slot: int32 = block.slot;
	if (slot < 0 || slot >= UNIFORM_SLOTS) {
		context.applyRange(block, declared);
		return;
	}
	const stamp: int32 = uniformStamp(slot);
	const last: SlotApply = slotApplies[slot];
	if (last.stillBound(block, declared, stamp, uniformWrites())) { return; }
	context.applyRange(block, declared);
	slotApplies[slot] = {
		block: block, declared: declared, stamp: uniformStamp(slot), writes: uniformWrites(),
	};
}

// The first `declared` floats of a block: a program that reads less than its material's block
// takes the head, since gpu3d.ms puts the features a caster drops last (emissiveBase).
// Only a shadow program may read less than its material's block; a colour pass reads all of it.
export function applyBlockHead(
	this context: DrawContext,
	block: UniformBlock,
	program: ProgramKey,
	declared: int32,
): void {
	if (block.length < declared) { stopOnShortBlock(program, block, declared); }
	if (program.preset != Preset.Shadow && block.length != declared) {
		stopOnLongBlock(program, block, declared);
	}
	context.applyOnce(block, declared);
}

function stopOnShortBlock(program: ProgramKey, block: UniformBlock, declared: int32): void {
	console.log(`void3d: ${program.describe()} reads ${declared} floats of slot ${block.slot} ` +
		`and its material's block holds ${block.length}`);
	unreachable;
}

function stopOnLongBlock(program: ProgramKey, block: UniformBlock, declared: int32): void {
	console.log(`void3d: ${program.describe()} reads ${declared} floats of slot ${block.slot}, ` +
		`so a block of ${block.length} is not its own; only a shadow caster takes a head`);
	unreachable;
}

// An hxsl global texture (Heaps' `shadow.map`) of the sun, the shadowing spot and point, the
// environment's cubes (pbrIndirect's irrDiffuse and irrSpecular), the frame's clustered
// lights (clusterFrame.ms) and, for the decals, the scene depth, bound past a material's slots.
export struct SceneTexture {
	view: uint32;
	sampler: uint32;
	spotView: uint32;
	spotSampler: uint32;
	cubeView: uint32;
	envDiffuse: uint32;
	envSpecular: uint32;
	envSampler: uint32;
	lightRecords: uint32;
	clusterRecords: uint32;
	clusterIndices: uint32;
	clusterSampler: uint32;
	cookieView: uint32;
	cookieSampler: uint32;
	depthView: uint32;
	depthSampler: uint32;
}

export const NO_SCENE_TEXTURE: SceneTexture = {
	view: 0, sampler: 0, spotView: 0, spotSampler: 0, cubeView: 0, envDiffuse: 0, envSpecular: 0,
	envSampler: 0, lightRecords: 0, clusterRecords: 0, clusterIndices: 0, clusterSampler: 0,
	cookieView: 0, cookieSampler: 0, depthView: 0, depthSampler: 0,
};

// `rows` and `rowOffset` are slot 1's buffer and byte offset, 0 for a layout that reads none.
function bindItem(
	context: DrawContext,
	mesh: GpuMesh,
	rows: uint32,
	rowOffset: int32,
	material: Material,
	scene: SceneTexture,
	program: int32,
	kept: uint32 = 0,
): void {
	context.bindings[GPU3D_BINDING_VERTEX_BUFFER] =
		drawsQuads(mesh.layout) ? mesh.instanceBuffer : mesh.vertexBuffer;
	context.bindings[GPU3D_BINDING_VERTEX_BUFFER + 1] = rows;
	context.bindings[GPU3D_BINDING_VERTEX_OFFSET] = rowOffset as uint32;
	context.bindings[GPU3D_BINDING_INDEX_BUFFER] = mesh.indexBuffer;
	context.bindings[GPU3D_BINDING_VIEW] = material.texture0;
	context.bindings[GPU3D_BINDING_VIEW + 1] = material.texture1;
	context.bindings[GPU3D_BINDING_VIEW + 2] = material.texture2;
	context.bindings[GPU3D_BINDING_VIEW + 3] = material.texture3;
	context.bindings[GPU3D_BINDING_SAMPLER] = material.sampler0;
	context.bindings[GPU3D_BINDING_SAMPLER + 1] = material.sampler1;
	context.bindings[GPU3D_BINDING_VIEW + NORMAL_VIEW_SLOT] = material.texture5;
	context.bindings[GPU3D_BINDING_VIEW + REFLECTION_VIEW_SLOT] = material.texture15;
	context.bindings[GPU3D_BINDING_SAMPLER + REFLECTION_SAMPLER_SLOT] = material.sampler8;
	for (let role = 0; role < MATERIAL_TEXTURE_ROLES; role++) {
		const texture: TextureId = material.textureOf(role);
		if (!texture.isTexture()) { continue; }
		context.bindings[GPU3D_BINDING_VIEW + viewSlotOf(role)] = context.viewAt(texture.index);
		const sampler: int32 = samplerSlotOf(role);
		if (sampler >= 0) {
			context.bindings[GPU3D_BINDING_SAMPLER + sampler] =
				context.textures[texture.index].sampler;
		}
	}
	if (mesh.layout != VertexLayout.Fullscreen) { bindStandIns(context, material, program); }
	context.bindings[GPU3D_BINDING_VIEW + SHADOW_VIEW_SLOT] = scene.view;
	context.bindings[GPU3D_BINDING_SAMPLER + SHADOW_SAMPLER_SLOT] = scene.sampler;
	context.bindings[GPU3D_BINDING_VIEW + SPOT_SHADOW_VIEW_SLOT] = scene.spotView;
	context.bindings[GPU3D_BINDING_SAMPLER + SPOT_SHADOW_SAMPLER_SLOT] = scene.spotSampler;
	context.bindings[GPU3D_BINDING_VIEW + CUBE_SHADOW_VIEW_SLOT] = scene.cubeView;
	context.bindings[GPU3D_BINDING_VIEW + ENV_DIFFUSE_VIEW_SLOT] = scene.envDiffuse;
	context.bindings[GPU3D_BINDING_VIEW + ENV_SPECULAR_VIEW_SLOT] = scene.envSpecular;
	context.bindings[GPU3D_BINDING_SAMPLER + ENV_SAMPLER_SLOT] = scene.envSampler;
	context.bindings[GPU3D_BINDING_VIEW + LIGHT_RECORDS_VIEW_SLOT] = scene.lightRecords;
	context.bindings[GPU3D_BINDING_VIEW + CLUSTER_RECORDS_VIEW_SLOT] = scene.clusterRecords;
	context.bindings[GPU3D_BINDING_VIEW + CLUSTER_INDICES_VIEW_SLOT] = scene.clusterIndices;
	context.bindings[GPU3D_BINDING_SAMPLER + CLUSTER_SAMPLER_SLOT] = scene.clusterSampler;
	context.bindings[GPU3D_BINDING_VIEW + COOKIE_VIEW_SLOT] = scene.cookieView;
	context.bindings[GPU3D_BINDING_SAMPLER + COOKIE_SAMPLER_SLOT] = scene.cookieSampler;
	context.bindings[GPU3D_BINDING_VIEW + SCENE_DEPTH_VIEW_SLOT] = scene.depthView;
	context.bindings[GPU3D_BINDING_SAMPLER + SCENE_DEPTH_SAMPLER_SLOT] = scene.depthSampler;
	if (material.appFamily != 0) { bindAppTextures(context, material, program); }
	if (kept == 0) {
		applyBindings(context.bindings);
		return;
	}
	context.storage[KEPT_ROWS_SLOT] = { buffer: kept, offset: 0, size: 0 };
	applyStorageBindings(context.bindings, context.storage);
}

// The base texture's sampler also reads the emissive, normal and pbr maps, so while the base is
// unset it is the first of those maps' own.
function bindStandIns(context: DrawContext, material: Material, program: int32): void {
	const read: uint32 = doorTextureSlotMask(program);
	for (let role = 0; role < MATERIAL_TEXTURE_ROLES; role++) {
		const view: int32 = GPU3D_BINDING_VIEW + viewSlotOf(role);
		if ((read & slotBit(viewSlotOf(role))) == 0 || context.bindings[view] != 0 ||
			!material.leavesUnset(role)) {
			continue;
		}
		context.bindings[view] = context.standInViewOf(role);
		const sampler: int32 = samplerSlotOf(role);
		if (sampler < 0) { continue; }
		context.bindings[GPU3D_BINDING_SAMPLER + sampler] =
			role == 0 ? sharedSamplerOf(context, material) : context.standIns.sampler;
	}
}

function sharedSamplerOf(context: DrawContext, material: Material): uint32 {
	for (let role = 1; role < MATERIAL_TEXTURE_ROLES; role++) {
		const texture: TextureId = material.textureOf(role);
		if (samplerSlotOf(role) < 0 && texture.isTexture()) {
			return context.textures[texture.index].sampler;
		}
	}
	return context.standIns.sampler;
}

function bindAppTextures(context: DrawContext, material: Material, program: int32): void {
	const family = familyOf(material.appFamily);
	const views: Vec<int32> = family.viewsIn(program);
	const samplers: Vec<int32> = family.samplersIn(program);
	for (let k = 0; k < (views.length as int32); k++) {
		if (views[k] < 0) { continue; }
		context.bindings[GPU3D_BINDING_VIEW + views[k]] = context.viewAt(material.appTextures[k].index);
	}
	for (let k = 0; k < (samplers.length as int32); k++) {
		if (samplers[k] < 0) { continue; }
		context.bindings[GPU3D_BINDING_SAMPLER + samplers[k]] =
			context.textures[material.appTextures[k].index].sampler;
	}
}

// The view and sampler a context texture binds at, for a slot past a material's (the cookie's).
export function viewOf(this context: DrawContext, id: TextureId): uint32 {
	return context.viewAt(id.index);
}

export function samplerOf(this context: DrawContext, id: TextureId): uint32 {
	return context.textures[id.index].sampler;
}

// viewAt and textureReady read `owner.view` because `asView` stops on a stale texture.
function viewAt(this context: DrawContext, index: int32): uint32 {
	const target: RenderTarget | null = context.textureTargets[index];
	if (target !== null) { return target.asTexture(); }
	const owner: Texture | null = context.textures[index].texture;
	if (owner !== null) { return owner.view; }
	return 0;
}

function stopOnFeedbackTarget(index: int32): void {
	console.log(`void3d: drawItem samples texture ${index} from the render target this pass ` +
		"draws into; end the pass that writes it first");
	unreachable;
}

function stopOnClosedTargetTexture(index: int32): void {
	console.log(`void3d: drawItem samples texture ${index}, a render target that was ` +
		"closed; release the materials that sample it first");
	unreachable;
}

export function textureReady(this context: DrawContext, index: int32): boolean {
	const target: RenderTarget | null = context.textureTargets[index];
	if (target === null) {
		const owner: Texture | null = context.textures[index].texture;
		return owner !== null && owner.view != 0 && owner.generation == contextGeneration() &&
			context.textures[index].sampler != 0;
	}
	if (target.isClosed()) { stopOnClosedTargetTexture(index); }
	const generation: int32 = contextGeneration();
	if (target.image == 0 || target.generation != generation ||
		context.textures[index].samplerGeneration != generation) {
		return false;
	}
	if (target.isAttachedToOpenPass()) { stopOnFeedbackTarget(index); }
	return true;
}

function stopOnSharedPalette(program: ProgramKey): void {
	console.log(`void3d: drawItem batches skins on ${program.describe()}, which reads one palette ` +
		"block a draw; only the joint-storage program reads a palette per instance");
	unreachable;
}

function stopOnNoJointBuffer(program: ProgramKey): void {
	console.log(`void3d: drawItem draws ${program.describe()} with no joint buffer; ` +
		"beginFrame uploads the joints of the skins bound to the context");
	unreachable;
}

function stopOnUntakenInstances(program: ProgramKey, layout: VertexLayout): void {
	console.log(`void3d: drawItem draws ${program.describe()} on a ${layout.toString()} ` +
		"mesh with instances it does not take");
	unreachable;
}

function stopOnAlphaMismatch(program: ProgramKey, alpha: TextureAlpha): void {
	console.log(`void3d: drawItem draws ${program.describe()} for a ${alpha.toString()} ` +
		"material or texture; premultiplied input needs a premultiplied program, straight a " +
		"straight one");
	unreachable;
}

// A float picture keeps its own values only as data texels, and is encoded as a colour otherwise.
function stopOnFloatRole(texture: TextureId, colour: boolean): void {
	console.log(`void3d: drawItem reads float texture ${texture.index} as ${colour ? "a colour" : "data"}; ` +
		`add it with dataTexels ${colour ? "false" : "true"}`);
	unreachable;
}

function stopOnUnheldItem(): void {
	console.log("void3d: drawItem on an item its context does not hold; beginFrame refuses one");
	unreachable;
}

function stopOnUnheldBlock(slot: int32): void {
	console.log(`void3d: drawItem with a block at slot ${slot} its context does not hold`);
	unreachable;
}

function stopOnReplacedBlock(): void {
	console.log("void3d: drawItem with a material whose block is not the one it was added with");
	unreachable;
}

function stopOnReplacedTexture(): void {
	console.log("void3d: drawItem with a material whose texture is not the one it was added with");
	unreachable;
}

// One item into the current pass, whose attachments match `targets`, drawn with `program`:
// the material's own, or its key in the renderer's preset (gpu3d.ms drawnIn). `globals` are
// the pass-wide blocks (camera, lights) applied before the material's own.
export function drawItem(
	context: DrawContext,
	item: Readonly<DrawItem>,
	program: ProgramKey,
	targets: TargetLayout,
	globals: Readonly<Span<UniformBlock>>,
): void {
	if (context.closed) { stopOnClosedContext("drawItem"); }
	if (!context.hasMaterial(item.material)) { stopOnUnheldItem(); }
	const state: RenderState = context.materials[item.material.index].pass;
	drawItemWith(context, item, program, state, targets, globals, NO_SCENE_TEXTURE);
}

// A caster draws with h3d.mat.Material's "shadow" Pass state, not the material's main pass.
export function drawItemWith(
	context: DrawContext,
	item: Readonly<DrawItem>,
	program: ProgramKey,
	state: RenderState,
	targets: TargetLayout,
	globals: Readonly<Span<UniformBlock>>,
	scene: SceneTexture,
): void {
	if (context.closed) { stopOnClosedContext("drawItemWith"); }
	let rowOffset: int32 = NOT_STAGED;
	if (context.listActive) {
		rowOffset = context.takeListRows(1);
	} else {
		stageRows(context, 1);
		writeItemRow(context.rows, 0, item);
	}
	drawStaged(context, item, 1, rowOffset, program, state, targets, globals, scene);
}

// The items at `batch`, neighbours that differ only in their world matrices, as one instanced
// draw of their rows in their order (Bevy's batch_and_prepare_binned_render_phase). The pass
// list makes the batches: opaque items whose mesh, material and range are the same (sameBatch),
// so their program and state are too. `cutByBins` says the cull rows' bins cut the batch, which
// proved sameBatch already, so the items past the first are not read.
export function drawBatchWith(
	context: DrawContext,
	items: Readonly<Span<DrawItem>>,
	batch: Readonly<Span<int32>>,
	program: ProgramKey,
	state: RenderState,
	targets: TargetLayout,
	globals: Readonly<Span<UniformBlock>>,
	scene: SceneTexture,
	cutByBins: boolean = false,
): void {
	if (context.closed) { stopOnClosedContext("drawBatchWith"); }
	const count: int32 = batch.length as int32;
	if (count == 0) { return; }
	const first: Readonly<DrawItem> = items[batch[0]];
	let rowOffset: int32 = NOT_STAGED;
	if (context.listActive) {
		rowOffset = context.takeListRows(count);
	} else {
		stageRows(context, count);
	}
	if (rowOffset == NOT_STAGED || !cutByBins) {
		for (let i = 0; i < count; i++) {
			if (!first.sameBatch(items[batch[i]])) { stopOnMixedBatch(i); }
			if (rowOffset == NOT_STAGED) { writeItemRow(context.rows, i, items[batch[i]]); }
		}
	}
	drawStaged(context, first, count, rowOffset, program, state, targets, globals, scene);
}

const NOT_STAGED: int32 = -1;

export function drawKeptBatch(
	context: DrawContext,
	first: Readonly<DrawItem>,
	count: int32,
	slotOffset: int32,
	program: ProgramKey,
	state: RenderState,
	targets: TargetLayout,
	globals: Readonly<Span<UniformBlock>>,
	scene: SceneTexture,
	kept: uint32,
): void {
	if (context.closed) { stopOnClosedContext("drawKeptBatch"); }
	if (count == 0) { return; }
	drawStaged(context, first, count, slotOffset, program, state, targets, globals, scene, kept);
}

// The rows of every draw drawPassList or drawCasters will make over `order`, in one append: the
// batches are cut as those loops cut them, and each draw takes its rows by its place in the list
// (Bevy's one MeshUniform buffer per phase, each batch reading its range). endListRows ends it.
export function stageListRows(
	context: DrawContext,
	items: Readonly<Span<DrawItem>>,
	order: Readonly<Span<int32>>,
): void {
	cutListRows(context, items, order);
	appendListRows(context, order.length as int32);
}

export function cutListRows(
	context: DrawContext,
	items: Readonly<Span<DrawItem>>,
	order: Readonly<Span<int32>>,
): void {
	context.requireNoList("stageListRows");
	const count: int32 = order.length as int32;
	let stepStart: float64 = stepClock();
	let i: int32 = 0;
	while (i < count) {
		let end: int32 = i + 1;
		while (end < count && items[order[i]].sameBatch(items[order[end]])) { end = end + 1; }
		context.listCounts.push(end - i);
		i = end;
	}
	stepStart = endStep(STEP_STAGE_CUT, stepStart);
	stageRows(context, count);
	for (let row = 0; row < count; row++) {
		writeItemRow(context.rows, row, items[order[row]]);
	}
	const _rows: float64 = endStep(STEP_STAGE_ROWS, stepStart);
}

export function requireNoList(this context: DrawContext, call: string): void {
	if (context.closed) { stopOnClosedContext(call); }
	if (context.listActive) { stopOnNestedList(); }
}

export function appendListRows(context: DrawContext, count: int32): void {
	if (count == 0) { return; }
	const stepStart: float64 = stepClock();
	const offset: int32 = appendRows(context, count);
	const _appended: float64 = endStep(STEP_APPEND_ROWS, stepStart);
	context.listBuffer = context.rowBuffer;
	context.listOffset = offset;
	context.listNext = 0;
	context.listCursor = 0;
	context.listActive = true;
}

export function endListRows(context: DrawContext): void {
	context.listActive = false;
	while ((context.listCounts.length as int32) > 0) { context.listCounts.pop(); }
}

export function takeListRows(this context: DrawContext, count: int32): int32 {
	if (context.listNext >= (context.listCounts.length as int32) ||
		context.listCounts[context.listNext] != count) {
		stopOnListMismatch(context.listNext, count);
	}
	const offset: int32 = context.listOffset + context.listCursor * MESH_INSTANCE_STRIDE * 4;
	context.listCursor = context.listCursor + count;
	context.listNext = context.listNext + 1;
	return offset;
}

function stopOnNestedList(): void {
	console.log("void3d: stageListRows with a list already staged; endListRows ends it");
	unreachable;
}

function stopOnListMismatch(at: int32, count: int32): void {
	console.log(`void3d: draw ${at} of a staged list takes ${count} rows and the list staged ` +
		"another number; draw the items stageListRows was given, in its order");
	unreachable;
}

// Whether `item` can share an instanced draw with `first`: the same mesh, material and range,
// and nothing but a world matrix of its own.
export function sameBatch(this first: Readonly<DrawItem>, item: Readonly<DrawItem>): boolean {
	const range = item.range;
	const firstRange = first.range;
	const sameRange: boolean = range === null ? firstRange === null :
		firstRange !== null && range.base == firstRange.base && range.count == firstRange.count;
	return item.mesh.index == first.mesh.index && item.mesh.generation == first.mesh.generation &&
		item.material.index == first.material.index &&
		item.material.generation == first.material.generation && sameRange &&
		item.notShadowReceiver == first.notShadowReceiver && alone(first) && alone(item);
}

export function alone(item: Readonly<DrawItem>): boolean {
	if (item.instances !== null) { return false; }
	if (item.skin === null && item.skinGeometry === null) { return true; }
	const pose = item.skinPoseOf();
	return item.jointBase() >= 0 && storesJoints() && pose !== null &&
		pose.scene.context.materials[item.material.index].appFamily == 0;
}

function stopOnMixedBatch(at: int32): void {
	console.log(`void3d: drawBatchWith item ${at} differs from the first in more than its world ` +
		"matrix");
	unreachable;
}

export function stageRows(context: DrawContext, count: int32): void {
	const floats: int32 = count * MESH_INSTANCE_STRIDE;
	while ((context.rows.length as int32) < floats) { context.rows.push(0.0); }
}

// Heaps' Mat4 holds the translation in m41..m43, so row i of the affine is column i of the
// fields; the colour is white.
export function writeWorldRow(ref rows: Vec<float32>, at: int32, world: Mat4): void {
	const base: int32 = at * MESH_INSTANCE_STRIDE;
	rows[base] = world.m11;
	rows[base + 1] = world.m21;
	rows[base + 2] = world.m31;
	rows[base + 3] = world.m41;
	rows[base + 4] = world.m12;
	rows[base + 5] = world.m22;
	rows[base + 6] = world.m32;
	rows[base + 7] = world.m42;
	rows[base + 8] = world.m13;
	rows[base + 9] = world.m23;
	rows[base + 10] = world.m33;
	rows[base + 11] = world.m43;
	for (let i = 12; i < MESH_INSTANCE_STRIDE; i++) { rows[base + i] = 1.0; }
}

// A skinned instance's row names its skin's first joint in the x of the first vec4; its joints
// already include the world.
export function writeItemRow(ref rows: Vec<float32>, at: int32, item: Readonly<DrawItem>): void {
	writeWorldRow(rows, at, item.world);
	const base: int32 = item.jointBase();
	if (base >= 0) { rows[at * MESH_INSTANCE_STRIDE] = base as float32; }
}

// The first joint of the item's palette in the joint buffer, -1 for an item that is not skinned.
export function jointBase(this item: Readonly<DrawItem>): int32 {
	const pose = item.skinPoseOf();
	if (pose === null || item.skinPalette < 0 || item.skinPalette >= pose.jointBases.length) {
		return -1;
	}
	return pose.jointBases[item.skinPalette];
}

const MIN_ROW_FLOATS: int32 = 1024 * MESH_INSTANCE_STRIDE;

// Appends the `count` staged rows to the frame's row buffer and answers their byte offset. A
// frame that outgrows the buffer moves on to one twice as large; draws already made keep
// reading the old one, which goes at the next buryDoomed.
function appendRows(context: DrawContext, count: int32): int32 {
	const floats: int32 = count * MESH_INSTANCE_STRIDE;
	reserveStream(context, floats);
	const offset: int32 = appendBuffer(context.rowBuffer, context.rows[0..floats]);
	if (offset < 0) {
		console.log(`void3d: drawItem appended ${floats} row floats past the ` +
			`${context.rowFloats} its buffer holds`);
		unreachable;
	}
	context.rowsUsed = context.rowsUsed + floats;
	return offset;
}

// The byte offset of `slots` in the frame's stream buffer, which the draws of the list read
// until it ends (a later append may move the stream to a new buffer: `listBuffer` keeps this one).
export function appendSlots(context: DrawContext, slots: Readonly<Span<uint32>>): int32 {
	const count: int32 = slots.length as int32;
	reserveStream(context, count);
	const offset: int64 = doorAppendBufferOf(context.rowBuffer, slots);
	if (offset < 0) {
		console.log(`void3d: appendSlots appended ${count} slots past the ` +
			`${context.rowFloats} words its buffer holds`);
		unreachable;
	}
	context.rowsUsed = context.rowsUsed + count;
	context.listBuffer = context.rowBuffer;
	return offset as int32;
}

function reserveStream(context: DrawContext, floats: int32): void {
	const generation: int32 = contextGeneration();
	if (context.rowBuffer != 0 && context.rowGeneration != generation) { context.rowBuffer = 0; }
	const frame: uint32 = frameIndex();
	if (context.rowFrame != frame) {
		context.rowFrame = frame;
		context.rowsUsed = 0;
	}
	if (context.rowBuffer == 0 || context.rowsUsed + floats > context.rowFloats) {
		let size: int32 = Math.max(context.rowFloats * 2, MIN_ROW_FLOATS);
		while (size < floats) { size = size * 2; }
		doom(context, context.rowBuffer, context.rowGeneration);
		context.rowBuffer = makeTransientBuffer(size);
		if (context.rowBuffer == 0) {
			console.log(`void3d: drawItem could not make a row buffer of ${size} floats`);
			unreachable;
		}
		context.rowGeneration = generation;
		context.rowFloats = size;
		context.rowsUsed = 0;
	}
}

// The pipeline the last draw got, and every input its key was made of, with the context and its
// generation: a draw that repeats them takes the id again without making the key. A pipeline
// exists only while its program's shader does, and releasePipelines drops both.
export struct PipelineMemo {
	serial: int32;
	generation: int32;
	program: int32;
	layout: VertexLayout;
	indexed: boolean;
	format: IndexType;
	state: RenderState;
	targets: TargetLayout;
	pipeline: uint32;
}

export function holds(
	this memo: PipelineMemo,
	next: PipelineMemo,
	shaderLive: boolean,
): boolean {
	return shaderLive && memo.serial == next.serial && memo.generation == next.generation &&
		memo.program == next.program && memo.layout == next.layout &&
		memo.indexed == next.indexed && memo.format == next.format &&
		memo.state == next.state && memo.targets == next.targets;
}

let pipelineMemo: PipelineMemo | null = null;

// A frame that only prepares pipelines (forwardRenderer precompileFrame) builds them until its
// budget is spent, then holds back each draw whose pipeline is unbuilt, as Babylon skips a submesh
// whose effect is not ready (Meshes/mesh.pure.ts:4021-4035 @dafb8b0); one build always runs, so
// every frame advances.
class Precompile {
	until: float64 = 0.0;
	built: int32 = 0;
	held: int32 = 0;

	// Whether the budget holds the next build back; one it lets through is counted.
	spent(): boolean {
		if (this.built > 0 && performance.now() > this.until) {
			this.held++;
			return true;
		}
		this.built++;
		return false;
	}
}

let precompiling: Precompile | null = null;

export function openPrecompile(budgetMs: float64): void {
	if (precompiling !== null) {
		console.log("void3d: openPrecompile inside a precompile frame");
		unreachable;
	}
	let p = new Precompile();
	p.until = performance.now() + budgetMs;
	precompiling = p;
}

// The draws this precompile frame held back for an unbuilt pipeline.
export function closePrecompile(): int32 {
	const p = precompiling;
	if (p === null) {
		console.log("void3d: closePrecompile without openPrecompile");
		unreachable;
	}
	precompiling = null;
	return p.held;
}

// In a precompile frame, builds the item's program and pipeline before its textures are read,
// since a program does not depend on them; false when the budget holds the draw back.
function precompiled(
	context: DrawContext,
	material: Material,
	mesh: GpuMesh,
	program: ProgramKey,
	state: RenderState,
	targets: TargetLayout,
	kept: uint32,
): boolean {
	const p = precompiling;
	if (p === null) { return true; }
	const layout: VertexLayout = kept != 0 ? VertexLayout.LitResident : mesh.layout;
	let linked: int32 = material.appFamily == 0 ? builtDoorProgram(program) : appProgramOf(material, program);
	const unlinked = linked < 0;
	if (unlinked) {
		if (p.spent()) { return false; }
		linked = doorProgram(program);
	}
	const standing = pipelineAhead(context.pipelines, linked, doorLayout(layout), mesh.isIndexed(), state, targets, mesh.indexType());
	if (standing == PipelineStanding.Waits) {
		p.held++;
		return false;
	}
	if (standing == PipelineStanding.Missing && !unlinked && p.spent()) { return false; }
	const _pipeline: uint32 = context.pipelineOf(linked, mesh, layout, state, targets);
	return true;
}

function pipelineOf(
	this context: DrawContext,
	doorId: int32,
	mesh: GpuMesh,
	layout: VertexLayout,
	state: RenderState,
	targets: TargetLayout,
): uint32 {
	const asked: PipelineMemo = {
		serial: context.serial, generation: contextGeneration(), program: doorId,
		layout: layout, indexed: mesh.isIndexed(), format: mesh.indexType(), state: state,
		targets: targets.resolved(), pipeline: 0,
	};
	const memo = pipelineMemo;
	const shaderLive: boolean = !context.pipelines.closed &&
		doorId < (context.pipelines.shaders.length as int32) &&
		context.pipelines.shaders[doorId] != 0;
	if (memo !== null && memo.holds(asked, shaderLive)) { return memo.pipeline; }
	const pipeline: uint32 = pipelineFor(
		context.pipelines, doorId, doorLayout(asked.layout), asked.indexed, state, asked.targets,
		asked.format,
	);
	pipelineMemo = { ...asked, pipeline: pipeline };
	return pipeline;
}

// One draw of `item`'s mesh, material and range, over the `staged` rows stageRows holds (or the
// ones at `rowOffset` of the staged list), or over its InstanceRun when it has one.
function drawStaged(
	context: DrawContext,
	item: Readonly<DrawItem>,
	staged: int32,
	rowOffset: int32,
	program: ProgramKey,
	state: RenderState,
	targets: TargetLayout,
	globals: Readonly<Span<UniformBlock>>,
	scene: SceneTexture,
	kept: uint32 = 0,
): void {
	if (!context.hasMesh(item.mesh) || !context.hasMaterial(item.material)) { stopOnUnheldItem(); }
	for (const block of globals) {
		if (!context.uniforms.holds(block)) { stopOnUnheldBlock(block.slot); }
	}
	if (!context.keepsItsUniforms(item.material)) { stopOnReplacedBlock(); }
	if (!context.keepsItsTexture(item.material)) { stopOnReplacedTexture(); }
	const material: Material = context.materials[item.material.index];
	const mesh: GpuMesh = context.meshes[item.mesh.index];
	if (!item.validRange(context.logicalElementCount(item.mesh.index)) ||
		!item.validSkin(program)) {
		console.log("void3d: drawItem with invalid skin pose or element range");
		unreachable;
	}
	if (!item.validInstances(context, program)) { stopOnUntakenInstances(program, mesh.layout); }
	if (staged > 1 && program.skinned && !program.jointStorage) { stopOnSharedPalette(program); }
	const run = item.instances;
	const rowsRead: boolean = readsInstanceRows(mesh.layout);
	const instanceCount: int32 = run !== null ? run.count : rowsRead ? staged : mesh.instanceCount;
	if (mesh.hasNothingToDraw() || instanceCount == 0) { return; }
	if (context.meshStorage[item.mesh.index] == VertexStorage.Pending) {
		console.log("void3d: drawItem on a dynamic mesh whose vertices were not uploaded; " +
			"beginFrame uploads them, so this frame changed the mesh after it began");
		unreachable;
	}
	const declared: TextureAlpha = material.program.premultiplied ?
		TextureAlpha.Premultiplied : TextureAlpha.Straight;
	// Depth has no colour to premultiply, and the alpha a caster cuts by is the same either way.
	const colored: boolean = program.preset != Preset.Shadow;
	if (colored && program.premultiplied != material.program.premultiplied) {
		stopOnAlphaMismatch(program, declared);
	}
	if (!precompiled(context, material, mesh, program, state, targets, kept)) { return; }
	for (let role = 0; role < MATERIAL_TEXTURE_ROLES; role++) {
		const texture: TextureId = material.textureOf(role);
		if (!texture.isTexture()) { continue; }
		const alpha: TextureAlpha = context.textureAlphas[texture.index];
		if (colored && colorRole(role) && alpha != declared) {
			stopOnAlphaMismatch(program, alpha);
		}
		if (!context.textureReady(texture.index)) { return; }
		const texels: Texture | null = context.textures[texture.index].texture;
		if (colored && texels !== null && texels.format == PixelFormat.Rgba16f && texels.linear == colorRole(role)) {
			stopOnFloatRole(texture, colorRole(role));
		}
	}
	for (const texture of material.appTextures) {
		if (!context.textureReady(texture.index)) { return; }
	}
	const globalProgram: int32 = material.appFamily == 0 ? doorProgram(program) : appProgramOf(material, program);
	if (program.jointStorage && context.joints.buffer == 0) { stopOnNoJointBuffer(program); }
	const joints: uint32 = program.jointStorage ? context.joints.buffer : 0;
	const layout: VertexLayout = kept != 0 ? VertexLayout.LitResident : mesh.layout;
	const pipeline: uint32 =
		context.pipelineOf(globalProgram, mesh, layout, state, targets);
	applyPipeline(pipeline);
	if (state.stencil != null) { applyStencilReference(state.stencil.reference); }
	if (kept != 0) {
		bindItem(context, mesh, context.listBuffer, rowOffset, material, scene, globalProgram, kept);
	} else if (run !== null) {
		if (context.meshStorage[run.stream.index] == VertexStorage.Pending &&
			!uploadKeptRows(context, run.stream.index)) {
			console.log("void3d: drawItem could not upload a remade instance stream's kept rows");
			unreachable;
		}
		const stream: GpuMesh = context.meshes[run.stream.index];
		bindItem(context, mesh, stream.instanceBuffer, run.first * MESH_INSTANCE_STRIDE * 4,
			material, scene, globalProgram);
	} else if (rowsRead && rowOffset != NOT_STAGED) {
		bindItem(context, mesh, context.listBuffer, rowOffset, material, scene, globalProgram, joints);
	} else if (rowsRead) {
		const offset: int32 = appendRows(context, staged);
		bindItem(context, mesh, context.rowBuffer, offset, material, scene, globalProgram, joints);
	} else {
		bindItem(context, mesh, 0, 0, material, scene, globalProgram);
	}
	const pose = item.skinPoseOf();
	if (pose !== null && !program.jointStorage) {
		pose.palettes[item.skinPalette].writePalette(pose.jointMatrices, context.joints.block);
		applyUniforms(SKIN_UNIFORM_SLOT, context.joints.block);
	}
	for (const block of globals) {
		if (context.pipelines.declaresBlock(globalProgram, block.slot)) {
			context.applyOnce(block, block.length);
		}
	}
	if (material.appFamily != 0) {
		const slot: int32 = familyOf(material.appFamily).slotIn(globalProgram);
		if (slot >= 0) { context.applyOnce({ ...material.appBlock, slot: slot }, material.appBlock.length); }
	}
	// A caster that does not cut reads none of its material's block.
	if (material.uniforms.length > 0 &&
		context.pipelines.declaresBlock(globalProgram, material.uniforms.slot)) {
		const declared: int32 = uniformBlockLength(program, material.uniforms.slot);
		context.applyBlockHead(material.uniforms, program, declared);
	}
	const range = item.range;
	const record: uint32 = run !== null ? context.meshes[run.stream.index].drawRecord : mesh.drawRecord;
	if (record != 0) {
		if (!mesh.isIndexed() || range !== null) { stopOnIndirectShape(); }
		drawCounted(record);
	} else if (range === null) {
		draw(0, mesh.elementCount(), instanceCount);
	} else {
		draw(range.base, range.count, instanceCount);
	}
}

function stopOnIndirectShape(): never {
	console.log("void3d: a stream a compute pass writes draws a whole indexed mesh; this node's mesh has no " +
		"index buffer or draws a range of it");
	unreachable;
}

// The program an appMaterial family draws `key` with; the renderer refuses a row the family lacks
// before a draw reaches here.
function appProgramOf(material: Material, key: ProgramKey): int32 {
	const family = familyOf(material.appFamily);
	const program: int32 = family.programFor(programRow(key));
	if (program < 0) {
		console.log(`void3d: appMaterial ${family.name} has no program for ${key.describe()}`);
		unreachable;
	}
	return program;
}

export function closeContext(context: DrawContext): void {
	if (context.closed) { stopOnClosedContext("closeContext"); }
	if (passState() != PassState.None) {
		console.log("void3d: closeContext with a pass open; endPass ends it");
		unreachable;
	}
	const meshes: int32 = context.liveMeshes();
	const materials: int32 = context.liveMaterials();
	const textures: int32 = context.liveTextures();
	const ranges: int32 = context.uniforms.liveRanges();
	if (meshes + materials + textures + ranges > 0) {
		stopOnLiveHolds(context, meshes, materials, textures, ranges);
	}
	const generation: int32 = contextGeneration();
	doom(context, context.rowBuffer, context.rowGeneration);
	context.rowBuffer = 0;
	releaseSkinJoints(context.joints);
	const _buried: int32 = buryDoomed(context, generation);
	closeStandIns(context);
	if (context.samplerGeneration == generation) {
		for (const sampler of context.samplers) {
			if (sampler != 0) { destroySampler(sampler); }
		}
	}
	for (let i = 0; i < SAMPLER_SETTINGS; i++) { context.samplers[i] = 0; }
	if (context.samplerGeneration == generation) {
		for (const entry of context.mipSamplers) { destroySampler(entry.id); }
	}
	while ((context.mipSamplers.length as int32) > 0) { context.mipSamplers.pop(); }
	if (!context.uniforms.closed) { closeUniformPool(context.uniforms); }
	context.closed = true;
}

export function isClosed(this context: DrawContext): boolean {
	return context.closed;
}

export function requireOpen(this context: DrawContext, call: string): void {
	if (context.closed) { stopOnClosedContext(call); }
}

function stopOnLiveHolds(
	context: DrawContext,
	meshes: int32,
	materials: int32,
	textures: int32,
	ranges: int32,
): void {
	let pins: int32 = 0;
	for (const pinned of context.meshPins) { pins = pins + pinned; }
	for (const pinned of context.materialPins) { pins = pins + pinned; }
	for (const pinned of context.texturePins) { pins = pins + pinned; }
	console.log(
		`void3d: closeContext with holds still live: meshes ${meshes}, materials ${materials}, ` +
		`textures ${textures}, uniform ranges ${ranges}, pins ${pins}`,
	);
	unreachable;
}

function stopOnClosedContext(call: string): void {
	console.log(`void3d: ${call} on a draw context that was closed`);
	unreachable;
}
