// Draw items and the tables they index. The renderer consumes a flat list of DrawItem, not the
// scene tree (docs/VOID3D.md, Porting rules): a scene flattens into items when its structure
// changes, and every frame only rewrites their world matrices.
//
// DrawContext owns everything items point into: GPU meshes, materials, textures, the uniform pool
// and the pipeline cache. Items and materials are plain values holding indices and handles.

export {
	GpuTexture,
	MipSampler,
	DoomedTexture,
	DoomedBuffer,
	DrawContext,
	VertexStorage,
	withUniformCapacity,
	withGrowingUniforms,
	KEPT_ROWS_SLOT,
	isClosed,
	requireOpen,
	RecordedRows,
} from "./draw/context";
export {
	MeshId,
	MaterialId,
	NO_MESH,
	NO_MATERIAL,
	HandleError,
	issuedMesh,
	issuedMaterial,
	issuedTexture,
	hasMesh,
	hasMaterial,
	liveMeshes,
	liveMaterials,
	hasTexture,
	liveTextures,
} from "./draw/handles";
export {
	GpuMesh,
	isIndexed,
	indexType,
	elementCount,
	meshFor,
	EXTERNAL_GENERATION,
	QUAD_VERTEX_COUNT,
	fullscreen,
	billboards,
	isQuadShaped,
	hasNothingToDraw,
	isStale,
	STREAM_INSTANCE_STRIDE,
	MESH_INSTANCE_STRIDE,
	isStream,
	streamMesh,
} from "./draw/gpuMesh";
export {
	DrawRange,
	DrawItem,
	programOf,
	drawnFor,
	localBounds,
	InstanceRun,
	validRange,
	validInstances,
	skinPoseOf,
	validSkin,
	sameBatch,
	alone,
	jointBase,
} from "./draw/item";
export { doom, buryDoomed } from "./draw/doomed";
export {
	retainMesh,
	releaseMesh,
	pinMesh,
	unpinMesh,
	meshPinned,
	tallyMeshPin,
	clearMeshTally,
} from "./draw/meshHolders";
export {
	StreamError,
	StreamWriter,
	addStreamMesh,
	reserveStream,
	writeStream,
	GpuStreamBuffers,
	gpuStreamBuffers,
	streamLayout,
	drawGpuStream,
	writeStreamRows,
	streamRevisionOf,
} from "./draw/streams";
export {
	logicalElementCount,
	MeshWriteError,
	MeshUploadError,
	addMesh,
	addMeshData,
	addDynamicMeshData,
	setMeshVertices,
	uploadDirtyMeshes,
	rebuildableMeshes,
	staleMeshes,
	rebuildMeshes,
} from "./draw/meshes";
export { MaterialError, slotBit } from "./draw/materialFits";
export {
	materialPinned,
	addMaterial,
	keepsItsUniforms,
	keepsItsTexture,
	retainMaterial,
	releaseMaterial,
	pinMaterial,
	unpinMaterial,
	tallyMaterialPin,
	clearMaterialTally,
} from "./draw/materials";
export { samplerSlot, linearClampSampler, levelSampler } from "./draw/samplers";
export { texturePinned, retainTexture, releaseTexture } from "./draw/textureSlots";
export { addImageTexture, imagesArrived, takeArrivedImages } from "./draw/imageTextures";
export { addTexture, addTextureMip, addTargetTexture, rebuildTextures } from "./draw/textures";
export {
	reserveUniforms,
	releaseUniforms,
	writeUniforms,
	reserveBlock,
	releaseBlock,
	writeBlock,
	SlotApply,
	stillBound,
	applyBlockHead,
} from "./draw/blocks";
export {
	makeTextureStandIns,
	standInViewOf,
	SceneTexture,
	NO_SCENE_TEXTURE,
	viewOf,
	samplerOf,
	textureReady,
} from "./draw/bindings";
export {
	stageListRows,
	cutListRows,
	requireNoList,
	appendListRows,
	endListRows,
	takeListRows,
	stageRows,
	writeWorldRow,
	writeItemRow,
	appendSlots,
} from "./draw/rows";
export { PipelineMemo, holds, openPrecompile, closePrecompile } from "./draw/pipelines";
export {
	drawItem, drawItemWith, drawBatchWith, drawKeptBatch, drawRecordedBatch,
} from "./draw/drawItem";
export { closeContext } from "./draw/close";
