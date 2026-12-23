// The GPU target's update for a system that collides, triggers or is pushed by fields: gpuExecutor.ms's
// own with what T0 runs between its forces and its limits, and after the move (system.ms
// updateParticles, in its order), over the tables of collision.ms and the textures the app placed. A
// system that has none of it keeps the smaller kernel.

import { ParticleSystemAsset, noVolume } from "./asset";
import { colliderTable, fieldTable, sdfRows, vectorFieldRows, volumeWords } from "./collision";
import {
	ColliderTable, Contact, DEPTH_READS, DepthRows, DepthSweep, SDF_READS, SURFACE_NONE, SweepPath, collided, contactPoint,
	depthContact, depthRead, depthSweep, landed, nearer, noContact, noDepth, sdfContact, sdfRead, sdfSweep, sweepSurface,
	triggerBits, triggerKills, withOverlap,
} from "./collisionBlock";
import { AGE, LIFETIME, PENDING, POS_X, POS_Y, POS_Z, SIZE_X, VEL_X, VEL_Y, VEL_Z } from "./columns";
import {
	FieldTable, SdfRows, VectorFieldRows, accelerations, conformToSdf, conformToSphere, sdfPoint, sdfTap, throughForceField,
	throughVectorField, vectorFieldPoint,
} from "./fieldBlock";
import { COUNT_DEAD, GpuUpdate, INSIDE, SimInput, Struck, cell, kept } from "./gpuExecutor";
import { StepBindings } from "./stepBindings";
import { modulesOf, movesOf } from "./moduleValues";
import {
	SimParams, SimParticle, ageParticle, fallen, forced, isDead, particleStep, settled, simReadSlot, simStride,
} from "./simBlocks";
import { shaderCompute } from "../shader/program";
import {
	Texture3d, Vec3f, Vec4f, atomicAdd, atomicLoad, saturate, textureLoad, textureSampleLevel, vec2i, vec2u, vec3f, vec4f,
} from "../shader/std";
import { FilterMode, Wrap } from "../gpu/state";
import { DOOR_BUFFER_STORAGE, PixelFormat, doorDestroyBuffer, doorMakeBufferOf, doorUpdateBufferOf } from "../gpu/doorGpu";
import { spawnOnProgram } from "./gpuSpawnOn";
import { onPlaced } from "./shape";
import {
	contextGeneration, destroyImage, destroyView, makeImage, makeSampler, makeTextureView, makeVolumeImage,
} from "../gpu/door";

function sdfTexel(b: StepBindings, at: Vec3f): float32 {
	return textureSampleLevel(b.distanceField, b.held, at, 0.0).x;
}

function distanceRows(b: StepBindings): SdfRows {
	return {
		toX: b.fields.sdfX, toY: b.fields.sdfY, toZ: b.fields.sdfZ, size: b.fields.sdfSize, center: b.fields.sdfCenter,
	};
}

function pushed(b: StepBindings, p: Vec3f, velocity: Vec3f, size: float32, multiplier: float32, dt: float32): Vec3f {
	let v: Vec3f = velocity;
	for (let k = 0; k < (b.fields.fieldCounts.x as int32); k++) {
		v = throughForceField(v, p, size, {
			at: b.fields.fieldRows[k * 4], push: b.fields.fieldRows[k * 4 + 1], range: b.fields.fieldRows[k * 4 + 2],
			drag: b.fields.fieldRows[k * 4 + 3],
		}, multiplier, dt);
	}
	if (b.fields.fieldCounts.y == 1.0) {
		const f: VectorFieldRows = {
			intoFieldX: b.fields.intoFieldX, intoFieldY: b.fields.intoFieldY, intoFieldZ: b.fields.intoFieldZ,
			outOfFieldX: b.fields.outOfFieldX, outOfFieldY: b.fields.outOfFieldY, outOfFieldZ: b.fields.outOfFieldZ,
			decode: b.fields.fieldDecode,
		};
		const at: Vec4f = vectorFieldPoint(p, f);
		if (at.w > 0.0) {
			v = throughVectorField(v, textureSampleLevel(b.vectorField, b.repeats, at.xyz, 0.0).xyz, f, dt);
		}
	}
	if (b.fields.fieldCounts.z == 1.0) { v = conformToSphere(v, p, b.fields.sphere, b.fields.spherePull, dt); }
	if (b.fields.fieldCounts.w == 1.0) {
		const f: SdfRows = distanceRows(b);
		const at: Vec4f = sdfPoint(p, f);
		const texels: Vec4f = vec4f(
			sdfTexel(b, sdfTap(at, 0)), sdfTexel(b, sdfTap(at, 1)), sdfTexel(b, sdfTap(at, 2)), sdfTexel(b, sdfTap(at, 3)),
		);
		v = conformToSdf(v, p, texels, f, b.fields.sdfPull, dt);
	}
	return v;
}

function firstMet(b: StepBindings, path: SweepPath): Contact {
	let best: Contact = noContact();
	for (let k = 0; k < (b.colliders.surfaceCounts.x as int32); k++) {
		best = sweepSurface(best, k, b.colliders.surfaceRows[k * 2], b.colliders.surfaceRows[k * 2 + 1], path);
	}
	if (best.surface >= 0) {
		best = landed(best, b.colliders.surfaceRows[best.surface * 2], b.colliders.surfaceRows[best.surface * 2 + 1], path);
	}
	if (b.colliders.surfaceResponse.w != 0.0) {
		const f: SdfRows = distanceRows(b);
		let q = sdfSweep(path);
		for (let k = 0; k < SDF_READS; k++) {
			if (q.read > 5) { break; }
			q = sdfRead(q, sdfTexel(b, sdfPoint(q.at, f).xyz), f, b.colliders.surfaceResponse.w, path);
		}
		best = nearer(best, sdfContact(q, path));
	}
	if (b.view.viewScreen.x > 0.0) {
		const view: DepthRows = {
			toPixelX: b.view.toPixelX, toPixelY: b.view.toPixelY, toPixelW: b.view.toPixelW,
			toSimX: b.view.toSimX, toSimY: b.view.toSimY, toSimZ: b.view.toSimZ, toSimW: b.view.toSimW,
			viewEye: b.view.viewEye, viewForward: b.view.viewForward, viewScreen: b.view.viewScreen,
		};
		let q: DepthSweep = depthSweep(path, view);
		for (let k = 0; k < DEPTH_READS; k++) {
			if (q.read > 4) { break; }
			q = depthRead(q, textureLoad(b.sceneDepth, q.texel, 0).x, path, view);
		}
		best = nearer(best, depthContact(q, path));
	}
	return best;
}

function overlapped(b: StepBindings, p: Vec3f, size: float32): uint32 {
	let now: uint32 = 0;
	const first: int32 = b.colliders.surfaceCounts.x as int32;
	for (let k = 0; k < (b.colliders.surfaceCounts.y as int32); k++) {
		const at: int32 = (first + k) * 2;
		now = withOverlap(
			now, k, b.colliders.surfaceRows[at], b.colliders.surfaceRows[at + 1], p, size * b.colliders.surfaceCounts.w,
		);
	}
	return now;
}

export function simInteractCs(input: SimInput, b: StepBindings): void {
	const s: SimParams = {
		gravity: b.params.gravity, turbulence: b.params.turbulence,
		driftCell: b.params.driftCell, driftFraction: b.params.driftFraction,
		noiseCell: b.params.noiseCell, noiseFraction: b.params.noiseFraction,
		counts: b.params.counts,
		words: b.params.words,
		start: b.params.start, looks: b.params.looks,
		motion: b.params.motion,
		speedLooks: b.params.speedLooks, modules: b.params.modules, origin: b.params.origin,
		emitter: b.params.emitter,
		acrossX: b.params.acrossX, acrossY: b.params.acrossY, acrossZ: b.params.acrossZ,
		backX: b.params.backX, backY: b.params.backY, backZ: b.params.backZ,
	};
	const k = input.id.x;
	const alive = atomicLoad(b.counters[simReadSlot(s)].v);
	if (k >= alive) { return; }
	const slot = b.readList[k].v;
	const stride = simStride(s);
	const loaded: SimParticle = {
		position: vec3f(b.columns[cell(POS_X, stride, slot)].v, b.columns[cell(POS_Y, stride, slot)].v, b.columns[cell(POS_Z, stride, slot)].v),
		velocity: vec3f(b.columns[cell(VEL_X, stride, slot)].v, b.columns[cell(VEL_Y, stride, slot)].v, b.columns[cell(VEL_Z, stride, slot)].v),
		move: vec3f(0.0, 0.0, 0.0),
		age: b.columns[cell(AGE, stride, slot)].v,
		lifetime: b.columns[cell(LIFETIME, stride, slot)].v,
		pending: b.columns[cell(PENDING, stride, slot)].v,
	};
	const aged = ageParticle(loaded, s);
	const wants = vec2u(vec2i(s.start.x as int32, 0)).x;
	let dead: boolean = isDead(aged);
	if (dead && wants < 4) {
		b.columns[cell(AGE, stride, slot)].v = aged.age;
		const top = atomicAdd(b.counters[COUNT_DEAD].v, 1);
		b.dead[top].v = slot;
		return;
	}
	const seed = b.seeds[slot].v;
	const dt = particleStep(aged, s);
	const values = modulesOf(b, s, seed, aged, saturate(aged.age / aged.lifetime));
	const size = b.columns[cell(SIZE_X, stride, slot)].v;
	const m = movesOf(b, s, aged, values, size, dt);
	let v: Vec3f = forced(aged.velocity, m, dt);
	v = v + accelerations(
		v, aged.position - s.origin.xyz, s.gravity.xyz * m.gravity, values.acceleration, b.colliders.surfaceResponse.z == 1.0,
	) * dt;
	v = pushed(b, aged.position, fallen(v, s, m, dt), size, values.external, dt);
	let p: SimParticle = settled(aged, s, m, v, dt);
	let struck: Struck = { met: false, at: p.position, normal: vec3f(0.0, 1.0, 0.0), left: 0.0 };
	if (!dead) {
		const path: SweepPath = {
			start: aged.position, displacement: p.move * (m.speedScale * dt), radius: size * b.colliders.surfaceCounts.z,
		};
		const c: Contact = firstMet(b, path);
		if (c.surface != SURFACE_NONE) {
			p = collided(p, p.move - p.velocity, path, c, m.speedScale * dt, values.collision, b.colliders.surfaceResponse);
			struck = { met: c.meets, at: contactPoint(path, c), normal: c.normal, left: dt * (1.0 - c.fraction) };
		}
		const triggers = vec2u(vec2i(b.colliders.surfaceCounts.y as int32, 0)).x;
		if (triggers > 0) {
			const was = vec2u(vec2i(b.columns[cell(INSIDE, stride, slot)].v as int32, 0)).x;
			const now = overlapped(b, p.position, size);
			b.columns[cell(INSIDE, stride, slot)].v = now as float32;
			dead = triggerKills(triggerBits(now, was, (1 << triggers) - 1), b.colliders.triggerKill);
		}
	}
	const _listed = kept(b, s, slot, seed, aged, p, values, struck, dead, dt);
}

shaderCompute(simInteractProgram, simInteractCs, [64, 1, 1]);

// ---- what a system binds ----

export function interacts(a: Borrow<ParticleSystemAsset>): boolean {
	return a.externalForces.enabled || a.accelerations.enabled || a.vectorField.enabled || a.conformToSphere.enabled
		|| a.conformToSdf.enabled || a.collision.enabled || a.trigger.enabled;
}

// A volume's texture, or its texels until the step that uploads them.
export struct GpuVolume {
	image: uint32;
	view: uint32;
	words: Vec<uint32>;
	width: int32;
	height: int32;
	depth: int32;
}

export struct GpuInteraction {
	needed: boolean;
	// Whether the update meets it, and whether spawns stand on it.
	updates: boolean;
	spawns: boolean;
	// The buffer of placeSpawnMesh's mesh, the rows it holds and which giving of the mesh they are.
	patches: uint32;
	patchRows: int32;
	patchesAt: int32;
	colliders: ColliderTable;
	fields: FieldTable;
	view: DepthRows;
	sceneDepth: uint32;
	vectorField: GpuVolume;
	distanceField: GpuVolume;
}

function noGpuVolume(): GpuVolume {
	return { image: 0, view: 0, words: [], width: 0, height: 0, depth: 0 };
}

export function inTable<T>(table: Result<T, string>): T {
	if (table.ok) { return table.value; }
	console.log(`particles: ${table.error}; SimTarget.Cpu takes any number`);
	unreachable;
}

export function create(this typeof GpuInteraction, asset: ParticleSystemAsset): GpuInteraction {
	return {
		needed: interacts(asset) || onPlaced(asset.shape), updates: interacts(asset), spawns: onPlaced(asset.shape),
		patches: 0, patchRows: 0, patchesAt: 0, colliders: inTable(colliderTable(asset, [])),
		fields: inTable(fieldTable(
			asset, [], vectorFieldRows(asset.vectorField, noVolume()), sdfRows(false, noVolume()),
		)), view: noDepth(), sceneDepth: 0,
		vectorField: noGpuVolume(), distanceField: noGpuVolume(),
	};
}

export function freeInteraction(ref it: GpuInteraction): void {
	it.vectorField = freed(it.vectorField);
	it.distanceField = freed(it.distanceField);
	if (it.patches != 0) { doorDestroyBuffer(it.patches); }
	it.patches = 0;
}

// Puts the mesh's rows on the GPU, in the buffer that held the last ones when they fit it; `alive` is false
// after a context loss took that.
export function placePatches(ref it: GpuInteraction, rows: Vec<Vec4f>, at: int32, alive: boolean): void {
	if (!alive) { it.patches = 0; }
	it.patchesAt = at;
	const count: int32 = rows.length as int32;
	if (count == 0) { return; }
	if (it.patches != 0 && it.patchRows == count) {
		const _written = doorUpdateBufferOf(it.patches, rows[0..count]);
		return;
	}
	if (it.patches != 0) { doorDestroyBuffer(it.patches); }
	it.patches = doorMakeBufferOf(DOOR_BUFFER_STORAGE, rows[0..count]);
	it.patchRows = count;
}

function freed(v: GpuVolume): GpuVolume {
	if (v.view != 0) { destroyView(v.view); }
	if (v.image != 0) { destroyImage(v.image); }
	return noGpuVolume();
}

// A volume's texels until updateOf uploads them: read once, at the system's first step and after a
// context loss took the textures.
export function waitingVolume(t: Texture3d): GpuVolume {
	return { image: 0, view: 0, words: volumeWords(t), width: t.width, height: t.height, depth: t.depth };
}

// What the step meets and is pushed by.
export function gather(
	ref it: GpuInteraction, colliders: ColliderTable, fields: FieldTable, view: DepthRows, sceneDepth: uint32,
): void {
	it.colliders = colliders;
	it.fields = fields;
	it.view = view;
	it.sceneDepth = sceneDepth;
}

function uploaded(v: GpuVolume): GpuVolume {
	if (v.words.length == 0) { return v; }
	const image = makeVolumeImage(v.width, v.height, v.depth, PixelFormat.Rgba16f, v.words);
	return { image, view: makeTextureView(image), words: [], width: v.width, height: v.height, depth: v.depth };
}

// Bound where a system has no texture of its own.
struct Spares {
	generation: int32;
	volume: uint32;
	image: uint32;
	repeats: uint32;
	held: uint32;
	rows: uint32;
}

let spares: Spares = { generation: -1, volume: 0, image: 0, repeats: 0, held: 0, rows: 0 };

function sparesNow(): Spares {
	if (spares.generation != contextGeneration()) {
		const volume: uint32[2] = [0, 0];
		const image: uint32[1] = [0];
		spares = {
			generation: contextGeneration(),
			volume: makeTextureView(makeVolumeImage(1, 1, 1, PixelFormat.Rgba16f, volume[0..2])),
			image: makeTextureView(makeImage(image[0..1], 1, 1)),
			repeats: makeSampler(FilterMode.Linear, Wrap.Repeat), held: makeSampler(FilterMode.Linear, Wrap.Clamp),
			rows: doorMakeBufferOf(DOOR_BUFFER_STORAGE, ([0.0] as float32[24])[0..24]),
		};
	}
	return spares;
}

export function updateOf(ref it: GpuInteraction): GpuUpdate {
	it.vectorField = uploaded(it.vectorField);
	it.distanceField = uploaded(it.distanceField);
	const spare = sparesNow();
	return {
		program: it.updates ? simInteractProgram : -1, init: it.spawns ? spawnOnProgram() : -1,
		patches: it.patches != 0 ? it.patches : spare.rows, colliders: it.colliders, fields: it.fields, view: it.view,
		vectorField: it.vectorField.view != 0 ? it.vectorField.view : spare.volume,
		distanceField: it.distanceField.view != 0 ? it.distanceField.view : spare.volume,
		sceneDepth: it.sceneDepth != 0 ? it.sceneDepth : spare.image,
		repeats: spare.repeats, held: spare.held,
	};
}
