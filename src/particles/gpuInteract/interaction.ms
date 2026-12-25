import { stop } from "../stop";
import { interacts } from "../simTarget";
import { ParticleSystemAsset, noVolume } from "../asset";
import { colliderTable, fieldTable, sdfRows, vectorFieldRows } from "../collision";
import { ColliderTable, DepthRows, noDepth } from "../collisionBlock";
import { FieldTable } from "../fieldBlock";
import { GpuUpdate } from "../gpuExecutor";
import { shaderCompute } from "../../shader/program";
import { Vec4f } from "../../shader/std";
import { FilterMode, Wrap } from "../../gpu/state";
import {
	DOOR_BUFFER_STORAGE, PixelFormat, doorDestroyBuffer, doorMakeBufferOf, doorUpdateBufferOf,
} from "../../gpu/doorGpu";
import { spawnOnProgram } from "../gpuSpawnOn";
import { onPlaced } from "../shape";
import {
	contextGeneration, makeImage, makeSampler, makeTextureView, makeVolumeImage,
} from "../../gpu/door";
import { simInteractCs } from "./kernel";
import { GpuVolume, destroy, noGpuVolume, upload } from "./volume";
import {
	BufferId, ImageViewId, NO_BUFFER, NO_SAMPLER, NO_VIEW, SamplerId,
} from "../../gpu/handles";

shaderCompute(simInteractProgram, simInteractCs, [64, 1, 1]);

export struct GpuInteraction {
	needed: boolean;
	// Whether the update meets it, and whether spawns stand on it.
	updates: boolean;
	spawns: boolean;
	// The buffer of placeSpawnMesh's mesh, the rows it holds and which giving of the mesh they are.
	patches: BufferId;
	patchRows: int32;
	patchesAt: int32;
	colliders: ColliderTable;
	fields: FieldTable;
	view: DepthRows;
	sceneDepth: ImageViewId;
	vectorField: GpuVolume;
	distanceField: GpuVolume;
}

export function inTable<T>(table: Result<T, string>): T {
	if (table.ok) { return table.value; }
	stop(`${table.error}; SimTarget.Cpu takes any number`);
}

export function create(this typeof GpuInteraction, asset: ParticleSystemAsset): GpuInteraction {
	return {
		needed: interacts(asset) || onPlaced(asset.shape), updates: interacts(asset),
		spawns: onPlaced(asset.shape),
		patches: NO_BUFFER, patchRows: 0, patchesAt: 0,
		colliders: inTable(colliderTable(asset, [])),
		fields: inTable(fieldTable(
			asset, [], vectorFieldRows(asset.vectorField, noVolume()), sdfRows(false, noVolume()),
		)), view: noDepth(), sceneDepth: NO_VIEW,
		vectorField: noGpuVolume(), distanceField: noGpuVolume(),
	};
}

export function freeInteraction(ref it: GpuInteraction): void {
	it.vectorField.destroy();
	it.distanceField.destroy();
	if (it.patches != NO_BUFFER) { doorDestroyBuffer(it.patches); }
	it.patches = NO_BUFFER;
}

// Puts the mesh's rows on the GPU, in the buffer that held the last ones when they fit it; `alive`
// is false after a context loss took that.
export function placePatches(
	ref it: GpuInteraction, rows: Vec<Vec4f>, at: int32, alive: boolean,
): void {
	if (!alive) { it.patches = NO_BUFFER; }
	it.patchesAt = at;
	const count: int32 = rows.length as int32;
	if (count == 0) { return; }
	if (it.patches != NO_BUFFER && it.patchRows == count) {
		const _written = doorUpdateBufferOf(it.patches, rows[0..count]);
		return;
	}
	if (it.patches != NO_BUFFER) { doorDestroyBuffer(it.patches); }
	it.patches = doorMakeBufferOf(DOOR_BUFFER_STORAGE, rows[0..count]);
	it.patchRows = count;
}

// What the step meets and is pushed by.
export function gather(
	ref it: GpuInteraction, colliders: ColliderTable, fields: FieldTable, view: DepthRows,
	sceneDepth: ImageViewId,
): void {
	it.colliders = colliders;
	it.fields = fields;
	it.view = view;
	it.sceneDepth = sceneDepth;
}

// Bound where a system has no texture of its own.
struct Spares {
	generation: int32;
	volume: ImageViewId;
	image: ImageViewId;
	repeats: SamplerId;
	held: SamplerId;
	rows: BufferId;
}

let spares: Spares = {
	generation: -1,
	volume: NO_VIEW,
	image: NO_VIEW,
	repeats: NO_SAMPLER,
	held: NO_SAMPLER,
	rows: NO_BUFFER,
};

function sparesNow(): Spares {
	if (spares.generation != contextGeneration()) {
		const volume: uint32[2] = [0, 0];
		const image: uint32[1] = [0];
		spares = {
			generation: contextGeneration(),
			volume: makeTextureView(makeVolumeImage(1, 1, 1, PixelFormat.Rgba16f, volume[0..2])),
			image: makeTextureView(makeImage(image[0..1], 1, 1)),
			repeats: makeSampler(FilterMode.Linear, Wrap.Repeat),
			held: makeSampler(FilterMode.Linear, Wrap.Clamp),
			rows: doorMakeBufferOf(DOOR_BUFFER_STORAGE, ([0.0] as float32[24])[0..24]),
		};
	}
	return spares;
}

export function updateOf(ref it: GpuInteraction): GpuUpdate {
	it.vectorField.upload();
	it.distanceField.upload();
	const spare = sparesNow();
	return {
		program: it.updates ? simInteractProgram : -1, init: it.spawns ? spawnOnProgram() : -1,
		patches: it.patches != NO_BUFFER ? it.patches : spare.rows, colliders: it.colliders,
		fields: it.fields, view: it.view,
		vectorField: it.vectorField.view != NO_VIEW ? it.vectorField.view : spare.volume,
		distanceField: it.distanceField.view != NO_VIEW ? it.distanceField.view : spare.volume,
		sceneDepth: it.sceneDepth != NO_VIEW ? it.sceneDepth : spare.image,
		repeats: spare.repeats, held: spare.held,
	};
}
