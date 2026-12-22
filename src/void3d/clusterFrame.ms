// A renderer's clustered lights on the GPU (docs/VOID3D.md "Clustered lights: how the clusters
// reach the shader"): each frame assigns collectLights' records to the view's clusters, fills the
// light block's cluster fields and rewrites the three data textures the lit programs read.

import { Mat4, vec3 } from "../math/math3d";
import {
	PixelFormat,
	contextGeneration,
	destroyImage,
	destroySampler,
	destroyView,
	frameIndex,
	makeDataImage,
	makeSampler,
	makeTextureView,
	updateDataFloats,
	updateDataWords,
} from "../gpu/door";
import { FilterMode, Wrap } from "../gpu/state";
import { CameraView } from "./camera";
import {
	ClusterAssignment,
	ClusterConfig,
	ClusterError,
	ClusterLight,
	ClusterLightKind,
	ClusterScratch,
	assignLightsInto,
} from "./clusters";
import {
	DATA_TEXTURE_WIDTH,
	DataTexture,
	RecordTexture,
	clusterParamsOf,
	fillClusterTexture,
	fillIndexTexture,
	fillRecordTexture,
} from "./clusterTextures";
import {
	LIGHT_COOKIE,
	LIGHT_CLUSTER_FACTORS,
	LIGHT_CLUSTER_GRID,
	LIGHT_CLUSTER_SCREEN,
	LIGHT_CLUSTER_VIEW,
	LIGHT_CUBE_CASTER,
	LIGHT_KIND_CAPSULE,
	LIGHT_KIND_POINT,
	LIGHT_KIND_RECTANGLE,
	LIGHT_KIND_SPOT,
	LIGHT_RECORD_COLOR,
	LIGHT_RECORD_LENGTH,
	LIGHT_RECORD_SHAPE,
	LIGHT_SPOT_CASTER,
	LIGHT_UNIFORM_LENGTH,
} from "./gpu3d";

export enum ClusterFrameError {
	RecordLength,
	NoView,
	Clusters,
	ImageRefused,
}

struct DataImage {
	image: uint32;
	view: uint32;
	height: int32;
}

const NO_IMAGE: DataImage = { image: 0, view: 0, height: 0 };
const NOT_KEPT: int32 = -1;

// With no view the depth is 0, which the perspective slice would take the log of.
const EMPTY_GRID_SLICES_LINEARLY: float32 = 1.0;

export interface ClusterFrame {
	config: ClusterConfig;
	recordImage: DataImage;
	clusterImage: DataImage;
	indexImage: DataImage;
	sampler: uint32;
	generation: int32;
	writtenFrame: uint32;
	farthestZ: float32 | null;
	closed: boolean;
	scratch: ClusterScratch;
	clusterLights: Vec<ClusterLight>;
	keptRecords: Vec<int32>;
	keptIndex: Vec<int32>;
	recordStaging: RecordTexture;
	clusterStaging: DataTexture;
	indexStaging: DataTexture;
}

export function create(this typeof ClusterFrame, config: ClusterConfig): ClusterFrame {
	return {
		config: config,
		recordImage: NO_IMAGE,
		clusterImage: NO_IMAGE,
		indexImage: NO_IMAGE,
		sampler: 0,
		generation: 0,
		writtenFrame: 0,
		farthestZ: null,
		closed: false,
		scratch: ClusterScratch.create(),
		clusterLights: [],
		keptRecords: [],
		keptIndex: [],
		recordStaging: { width: DATA_TEXTURE_WIDTH, height: 0, floats: [] },
		clusterStaging: { width: DATA_TEXTURE_WIDTH, height: 0, words: [] },
		indexStaging: { width: DATA_TEXTURE_WIDTH, height: 0, words: [] },
	};
}

export function recordCountOf(lights: Readonly<Span<float32>>): Result<int32, ClusterFrameError> {
	const extra: int32 = (lights.length as int32) - LIGHT_UNIFORM_LENGTH;
	if (extra < 0 || extra % LIGHT_RECORD_LENGTH != 0) {
		return Result.err(ClusterFrameError.RecordLength);
	}
	return Result.ok(extra / LIGHT_RECORD_LENGTH);
}

// Each record as clusters.ms sees it: a spot by its cone, any other shape by the sphere that holds
// every point it lights. A capsule or rectangle lights out to range from its nearest point, so
// its sphere grows by the shape's farthest reach from the centre. The cookie spot lights its
// square pyramid, so its cone is the one through the pyramid's corners.
export function clusterLightsOf(lights: Readonly<Span<float32>>, count: int32): Vec<ClusterLight> {
	let out: Vec<ClusterLight> = [];
	fillClusterLights(out, lights, count);
	return out;
}

// clusterLightsOf into `out`, which keeps its storage from frame to frame.
export function fillClusterLights(
	ref out: Vec<ClusterLight>,
	lights: Readonly<Span<float32>>,
	count: int32,
): void {
	for (let i = 0; i < count; i++) {
		const cookie: boolean = lights[LIGHT_COOKIE] == (i + 1) as float32;
		const at: int32 = LIGHT_UNIFORM_LENGTH + i * LIGHT_RECORD_LENGTH;
		const shape: int32 = at + LIGHT_RECORD_SHAPE;
		const kind: float32 = lights[shape + 3];
		const spot: boolean = kind == LIGHT_KIND_SPOT;
		const light: ClusterLight = {
			kind: spot ? ClusterLightKind.Spot : ClusterLightKind.Point,
			position: vec3(lights[at], lights[at + 1], lights[at + 2]),
			range: recordRange(lights, at),
			direction: spot ? vec3(lights[shape], lights[shape + 1], lights[shape + 2])
				: vec3(0.0, 0.0, 1.0),
			outerHalfAngle: !spot ? 0.0 : cookie ? cornerHalfAngle(lights[shape + 7]) :
				lights[shape + 7] * 0.5,
		};
		if (i < (out.length as int32)) { out[i] = light; } else { out.push(light); }
	}
	while ((out.length as int32) > count) { const _dropped = out.pop(); }
}

export function holdsShapedLight(lights: Readonly<Span<float32>>): boolean {
	const kind: int32 = LIGHT_RECORD_SHAPE + 3;
	for (let at: int32 = LIGHT_UNIFORM_LENGTH + kind; at < (lights.length as int32);
		at += LIGHT_RECORD_LENGTH) {
		if (lights[at] != LIGHT_KIND_POINT) { return true; }
	}
	return false;
}

// How far a record lights from its position: its range plus its shape's reach. collectLights asks
// the same question of a record it just wrote, so the frustum test of the two agrees.
export function recordRange(lights: Readonly<Span<float32>>, at: int32): float32 {
	const shape: int32 = at + LIGHT_RECORD_SHAPE;
	return (Math.abs(lights[at + LIGHT_RECORD_COLOR + 3]) as float32) + shapeReach(lights, shape, lights[shape + 3]);
}

function shapeReach(lights: Readonly<Span<float32>>, shape: int32, kind: float32): float32 {
	if (kind == LIGHT_KIND_CAPSULE) { return lights[shape + 4]; }
	if (kind == LIGHT_KIND_RECTANGLE) {
		return Math.hypot(lights[shape + 7], lights[shape + 11]) as float32;
	}
	return 0.0;
}

function cornerHalfAngle(fullAngle: float32): float32 {
	const half: float64 = (fullAngle * 0.5) as float64;
	return Math.atan(Math.SQRT2 * Math.tan(half)) as float32;
}

function emptyAssignment(): ClusterAssignment {
	return {
		grid: { x: 1, y: 1, z: 1, tileWidth: 1, tileHeight: 1 },
		near: 0.0,
		far: 0.0,
		farthestZ: 0.0,
		offsets: [0],
		counts: [0],
		pointCounts: [0],
		lightIndices: [],
	};
}

function writeQuad(
	out: Span<float32>,
	at: int32,
	x: float32,
	y: float32,
	z: float32,
	w: float32,
): void {
	out[at] = x;
	out[at + 1] = y;
	out[at + 2] = z;
	out[at + 3] = w;
}

// Keeps the records some cluster lists, as the reference writes only the lights its assignment
// found in view: `keptRecords` names them in record order, and the index lists and the
// block's shadow and cookie ids, which name a record, are renumbered to the kept ones. A named
// record no cluster lists is no longer a record, so its id becomes 0, which no record matches.
function keepListedRecords(
	ref frame: ClusterFrame,
	ref assignment: ClusterAssignment,
	count: int32,
	block: Span<float32>,
): void {
	while ((frame.keptIndex.length as int32) < count) { frame.keptIndex.push(NOT_KEPT); }
	for (let i = 0; i < count; i++) { frame.keptIndex[i] = NOT_KEPT; }
	for (const listed of assignment.lightIndices) { frame.keptIndex[listed] = 0; }
	while ((frame.keptRecords.length as int32) > 0) { const _dropped = frame.keptRecords.pop(); }
	for (let i = 0; i < count; i++) {
		if (frame.keptIndex[i] == NOT_KEPT) { continue; }
		frame.keptIndex[i] = frame.keptRecords.length as int32;
		frame.keptRecords.push(i);
	}
	for (let at = 0; at < (assignment.lightIndices.length as int32); at++) {
		assignment.lightIndices[at] = frame.keptIndex[assignment.lightIndices[at]];
	}
	renumberRecordId(frame, block, LIGHT_SPOT_CASTER, count);
	renumberRecordId(frame, block, LIGHT_CUBE_CASTER, count);
	renumberRecordId(frame, block, LIGHT_COOKIE, count);
}

function renumberRecordId(frame: ClusterFrame, block: Span<float32>, at: int32, count: int32): void {
	const named: int32 = block[at] as int32;
	if (named < 1 || named > count) { return; }
	const kept: int32 = frame.keptIndex[named - 1];
	block[at] = kept == NOT_KEPT ? 0.0 : (kept + 1) as float32;
}

// The frame's assignment of `lights` (collectLights' span) to `view`'s clusters, with the light
// block's cluster fields written into `block`. A frame with no positioned light needs no view: its
// one cluster lists nothing. `rowsFromBottom` is the backend's (door.ms originTopLeft negated).
export function assignFrame(
	this frame: ClusterFrame,
	lights: Readonly<Span<float32>>,
	view: CameraView | null,
	rowsFromBottom: boolean,
	block: Span<float32>,
): Result<ClusterAssignment, ClusterFrameError> {
	if (frame.closed) { stopOnClosed("assignFrame"); }
	const counted: Result<int32, ClusterFrameError> = recordCountOf(lights);
	if (!counted.ok) { return Result.err(counted.error); }
	const count: int32 = counted.value;
	const bottom: float32 = rowsFromBottom ? 1.0 : 0.0;
	if (count == 0) {
		while ((frame.keptRecords.length as int32) > 0) { const _dropped = frame.keptRecords.pop(); }
		writeQuad(block, LIGHT_CLUSTER_GRID, 1.0, 1.0, 1.0, EMPTY_GRID_SLICES_LINEARLY);
		writeQuad(block, LIGHT_CLUSTER_FACTORS, 0.0, 0.0, 0.0, 0.0);
		writeQuad(block, LIGHT_CLUSTER_VIEW, 0.0, 0.0, 0.0, 0.0);
		writeQuad(block, LIGHT_CLUSTER_SCREEN, bottom, (view === null ? 0 : view.texelHeight) as float32, 0.0, 0.0);
		return Result.ok(emptyAssignment());
	}
	if (view === null) { return Result.err(ClusterFrameError.NoView); }
	fillClusterLights(frame.clusterLights, lights, count);
	const assigned: Result<ClusterAssignment, ClusterError> = assignLightsInto(frame.scratch,
		frame.config, view, view.texelWidth, view.texelHeight, frame.farthestZ,
		frame.clusterLights);
	if (!assigned.ok) { return Result.err(ClusterFrameError.Clusters); }
	let assignment: ClusterAssignment = assigned.value;
	frame.farthestZ = assignment.farthestZ;
	const viewFromWorld: Mat4 = view.basis.makeCameraMatrix(view.eye);
	const clipFromView: Mat4 = viewFromWorld.inverseAffine() * view.viewProj;
	const params = clusterParamsOf(assignment, view.texelWidth, view.texelHeight,
		clipFromView.m44 > 0.5);
	const grid = params.clusterGrid;
	const factors = params.clusterFactors;
	const forward = view.basis.forward;
	keepListedRecords(frame, assignment, count, block);
	writeQuad(block, LIGHT_CLUSTER_GRID, grid.x, grid.y, grid.z, grid.w);
	writeQuad(block, LIGHT_CLUSTER_FACTORS, factors.x, factors.y, factors.z, factors.w);
	writeQuad(block, LIGHT_CLUSTER_VIEW, forward.x, forward.y, forward.z, -forward.dot(view.eye));
	writeQuad(block, LIGHT_CLUSTER_SCREEN, bottom, view.texelHeight as float32,
		(frame.keptRecords.length as int32) as float32, 0.0);
	return Result.ok(assignment);
}

function stopOnRefusedImage(): void {
	console.log("void3d: the GPU refused a clustered-light data texture or its sampler");
	unreachable;
}

function release(this image: DataImage): void {
	if (image.view != 0) { destroyView(image.view); }
	if (image.image != 0) { destroyImage(image.image); }
}

// The image to hold `height` rows: kept when it is current, the same size and not yet written
// this frame, as sokol updates an image once a frame.
function imageFor(
	frame: ClusterFrame,
	image: DataImage,
	height: int32,
	format: PixelFormat,
	rewrite: boolean,
): DataImage {
	const current: boolean = frame.generation == contextGeneration();
	if (image.image != 0 && current && !rewrite && image.height == height) { return image; }
	if (current) { image.release(); }
	const made: uint32 = makeDataImage(DATA_TEXTURE_WIDTH, height, format);
	if (made == 0) { stopOnRefusedImage(); }
	const view: uint32 = makeTextureView(made);
	if (view == 0) { stopOnRefusedImage(); }
	return { image: made, view: view, height: height };
}

// Rewrites the three data textures from `lights` and its assignment. A second write in one frame
// goes to new images, so the draws recorded before it keep reading the first.
export function uploadFrame(
	this frame: ClusterFrame,
	lights: Readonly<Span<float32>>,
	assignment: ClusterAssignment,
): Result<int32, ClusterFrameError> {
	if (frame.closed) { stopOnClosed("uploadFrame"); }
	const now: uint32 = frameIndex();
	const rewrite: boolean = frame.writtenFrame == now;
	fillRecordTexture(frame.recordStaging, lights, LIGHT_UNIFORM_LENGTH, frame.keptRecords);
	fillClusterTexture(frame.clusterStaging, assignment);
	fillIndexTexture(frame.indexStaging, assignment);
	if (frame.generation != contextGeneration()) { frame.sampler = 0; }
	const recordRows: int32 = frame.recordStaging.height;
	const clusterRows: int32 = frame.clusterStaging.height;
	const indexRows: int32 = frame.indexStaging.height;
	frame.recordImage =
		imageFor(frame, frame.recordImage, recordRows, PixelFormat.Rgba32f, rewrite);
	frame.clusterImage =
		imageFor(frame, frame.clusterImage, clusterRows, PixelFormat.Rgba32ui, rewrite);
	frame.indexImage =
		imageFor(frame, frame.indexImage, indexRows, PixelFormat.Rgba32ui, rewrite);
	if (frame.sampler == 0) {
		frame.sampler = makeSampler(FilterMode.Nearest, Wrap.Clamp);
		if (frame.sampler == 0) { stopOnRefusedImage(); }
	}
	frame.generation = contextGeneration();
	if (!updateDataFloats(frame.recordImage.image, frame.recordStaging.floats) ||
		!updateDataWords(frame.clusterImage.image, frame.clusterStaging.words) ||
		!updateDataWords(frame.indexImage.image, frame.indexStaging.words)) {
		return Result.err(ClusterFrameError.ImageRefused);
	}
	frame.writtenFrame = now;
	return Result.ok(assignment.lightIndices.length as int32);
}

export function recordsView(this frame: ClusterFrame): uint32 { return frame.recordImage.view; }
export function clustersView(this frame: ClusterFrame): uint32 { return frame.clusterImage.view; }
export function indicesView(this frame: ClusterFrame): uint32 { return frame.indexImage.view; }
export function clusterSampler(this frame: ClusterFrame): uint32 { return frame.sampler; }

function stopOnClosed(call: string): void {
	console.log(`void3d: ${call} on a closed cluster frame`);
	unreachable;
}

export function closeClusterFrame(frame: ClusterFrame): void {
	if (frame.closed) { stopOnClosed("closeClusterFrame"); }
	if (frame.generation == contextGeneration()) {
		frame.recordImage.release();
		frame.clusterImage.release();
		frame.indexImage.release();
		if (frame.sampler != 0) { destroySampler(frame.sampler); }
	}
	frame.recordImage = NO_IMAGE;
	frame.clusterImage = NO_IMAGE;
	frame.indexImage = NO_IMAGE;
	frame.sampler = 0;
	frame.closed = true;
}
