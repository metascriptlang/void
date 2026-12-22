// What particles meet and are pushed by (collisionBlock.ms, fieldBlock.ms): each block against its
// closed form, the modules on the CPU target, and a kernel that reads the packed tables and textures as
// the GPU target's does, run here on the CPU and held to the CPU target's own loops.

import {
	Sampler, Texture2d, Texture3d, Vec2i, Vec3f, Vec3u, Vec4f, access, binding, builtin, length, sampleType,
	textureLoad, textureSampleLevel, vec3f, vec4f,
} from "../shader/std";
import { shaderCompute } from "../shader/program";
import { Wrap } from "../gpu/state";
import { Mat4, Vec3, identity, vec3 } from "../math/math3d";
import {
	ColliderShape, CollisionPlane, ForceField, ForceFieldShape, ParticleCollider, ParticleSystemAsset,
	ParticleVolume, SdfCollision, SimTarget, SimulationSpace,
} from "../particles/asset";
import { constantCurve } from "../particles/curve";
import {
	COLLIDER_TABLE_SURFACES, ColliderTable, Contact, DEPTH_READS, DepthRows, DepthSweep, SDF_READS, SURFACE_DEPTH,
	SURFACE_NONE, SURFACE_SDF, SweepPath, collided, contactPoint, depthContact, depthRead, depthSweep, landed, nearer,
	noContact, sdfContact, sdfRead, sdfSweep, sweepSurface, triggerBits, triggerKills, withOverlap,
} from "../particles/collisionBlock";
import {
	colliderTable, depthRows, fieldTable, forceFieldRows, sampleVolume, sdfRows, sdfTexels, spherePull,
	surfaceRows, sweep, sweepSdf, vectorFieldRows, volumeWords,
} from "../particles/collision";
import {
	FieldTable, SdfRows, VectorFieldRows, conformToSdf, conformToSphere, sdfPoint, sdfTap, throughForceField,
	throughVectorField, vectorFieldPoint,
} from "../particles/fieldBlock";
import { DepthCamera } from "../particles/sceneDepth";
import { FIELD_TOLERANCE, VOLUME_SIDE, sphereField, twoWayField } from "./particleVolumes";
import { SimParticle } from "../particles/simBlocks";
import {
	ParticleSystem, ParticleSystemError, POS_X, POS_Y, POS_Z, VEL_X, VEL_Y, VEL_Z, playSystem, updateSystem,
} from "../particles/system";

// ---- the kernel ----

struct Cell {
	position: Vec4f;
	velocity: Vec4f;
	// x the surface met, y 1 when a trigger kills it.
	met: Vec4f;
}

struct ProbeInput {
	@builtin(globalInvocationId) id: Vec3u;
}

struct ProbeBindings {
	@binding(0) colliders: ColliderTable;
	@binding(1) fields: FieldTable;
	@binding(2) view: DepthRows;
	@binding(0) @access(read_write) cells: Cell[];
	@binding(1) vectorField: Texture3d;
	@binding(2) distanceField: Texture3d;
	@binding(3) @sampleType(unfilterable_float) sceneDepth: Texture2d;
	@binding(0) repeats: Sampler;
	@binding(1) held: Sampler;
}

const DT: float32 = 0.25;
const SIZE: float32 = 0.5;

function sdfTexel(b: ProbeBindings, at: Vec3f): float32 {
	return textureSampleLevel(b.distanceField, b.held, at, 0.0).x;
}

function probeSdf(b: ProbeBindings): SdfRows {
	return {
		toX: b.fields.sdfX, toY: b.fields.sdfY, toZ: b.fields.sdfZ, size: b.fields.sdfSize, center: b.fields.sdfCenter,
	};
}

function probeView(b: ProbeBindings): DepthRows {
	return {
		toPixelX: b.view.toPixelX, toPixelY: b.view.toPixelY, toPixelW: b.view.toPixelW,
		toSimX: b.view.toSimX, toSimY: b.view.toSimY, toSimZ: b.view.toSimZ, toSimW: b.view.toSimW,
		viewEye: b.view.viewEye, viewForward: b.view.viewForward, viewScreen: b.view.viewScreen,
	};
}

function pushed(b: ProbeBindings, p: Vec3f, velocity: Vec3f): Vec3f {
	let v: Vec3f = velocity;
	for (let k = 0; k < (b.fields.fieldCounts.x as int32); k++) {
		v = throughForceField(v, p, SIZE, {
			at: b.fields.fieldRows[k * 4], push: b.fields.fieldRows[k * 4 + 1], range: b.fields.fieldRows[k * 4 + 2],
			drag: b.fields.fieldRows[k * 4 + 3],
		}, 1.0, DT);
	}
	if (b.fields.fieldCounts.y == 1.0) {
		const f: VectorFieldRows = {
			intoFieldX: b.fields.intoFieldX, intoFieldY: b.fields.intoFieldY, intoFieldZ: b.fields.intoFieldZ,
			outOfFieldX: b.fields.outOfFieldX, outOfFieldY: b.fields.outOfFieldY, outOfFieldZ: b.fields.outOfFieldZ,
			decode: b.fields.fieldDecode,
		};
		const at: Vec4f = vectorFieldPoint(p, f);
		if (at.w > 0.0) {
			v = throughVectorField(v, textureSampleLevel(b.vectorField, b.repeats, at.xyz, 0.0).xyz, f, DT);
		}
	}
	if (b.fields.fieldCounts.z == 1.0) { v = conformToSphere(v, p, b.fields.sphere, b.fields.spherePull, DT); }
	if (b.fields.fieldCounts.w == 1.0) {
		const f: SdfRows = probeSdf(b);
		const at: Vec4f = sdfPoint(p, f);
		const texels: Vec4f = vec4f(
			sdfTexel(b, sdfTap(at, 0)), sdfTexel(b, sdfTap(at, 1)), sdfTexel(b, sdfTap(at, 2)), sdfTexel(b, sdfTap(at, 3)),
		);
		v = conformToSdf(v, p, texels, f, b.fields.sdfPull, DT);
	}
	return v;
}

function met(b: ProbeBindings, path: SweepPath): Contact {
	let best: Contact = noContact();
	for (let k = 0; k < (b.colliders.surfaceCounts.x as int32); k++) {
		best = sweepSurface(best, k, b.colliders.surfaceRows[k * 2], b.colliders.surfaceRows[k * 2 + 1], path);
	}
	if (best.surface >= 0) {
		best = landed(best, b.colliders.surfaceRows[best.surface * 2], b.colliders.surfaceRows[best.surface * 2 + 1], path);
	}
	if (b.colliders.surfaceResponse.w != 0.0) {
		const f: SdfRows = probeSdf(b);
		let q = sdfSweep(path);
		for (let k = 0; k < SDF_READS; k++) {
			if (q.read > 5) { break; }
			q = sdfRead(q, sdfTexel(b, sdfPoint(q.at, f).xyz), f, b.colliders.surfaceResponse.w, path);
		}
		best = nearer(best, sdfContact(q, path));
	}
	if (b.view.viewScreen.x > 0.0) {
		const view: DepthRows = probeView(b);
		let q: DepthSweep = depthSweep(path, view);
		for (let k = 0; k < DEPTH_READS; k++) {
			if (q.read > 4) { break; }
			q = depthRead(q, textureLoad(b.sceneDepth, q.texel, 0).x, path, view);
		}
		best = nearer(best, depthContact(q, path));
	}
	return best;
}

function overlapped(b: ProbeBindings, p: Vec3f): uint32 {
	let now: uint32 = 0;
	const first: int32 = b.colliders.surfaceCounts.x as int32;
	for (let k = 0; k < (b.colliders.surfaceCounts.y as int32); k++) {
		const at: int32 = (first + k) * 2;
		now = withOverlap(
			now, k, b.colliders.surfaceRows[at], b.colliders.surfaceRows[at + 1], p, SIZE * b.colliders.surfaceCounts.w,
		);
	}
	return now;
}

export function interactCs(input: ProbeInput, b: ProbeBindings): void {
	const i = input.id.x;
	const start: Vec3f = b.cells[i].position.xyz;
	const v: Vec3f = pushed(b, start, b.cells[i].velocity.xyz);
	const path: SweepPath = {
		start, displacement: v * DT, radius: SIZE * b.colliders.surfaceCounts.z,
	};
	let p: SimParticle = { position: start + v * DT, velocity: v, move: v, age: 0.0, lifetime: 1.0, pending: -1.0 };
	const c: Contact = met(b, path);
	if (c.surface != SURFACE_NONE) {
		p = collided(p, vec3f(0.0, 0.0, 0.0), path, c, DT, vec3f(0.5, 0.0, 0.0), b.colliders.surfaceResponse);
	}
	const bits = triggerBits(overlapped(b, p.position), 0, 1);
	b.cells[i].position = vec4f(p.position.x, p.position.y, p.position.z, p.age);
	b.cells[i].velocity = vec4f(p.velocity.x, p.velocity.y, p.velocity.z, 0.0);
	const killed: float32 = triggerKills(bits, b.colliders.triggerKill) ? 1.0 : 0.0;
	b.cells[i].met = vec4f(c.surface as float32, killed, 0.0, 0.0);
}

when (!(webgl2 || (android && !voidVulkan) || (linux && voidGles3) || voidDummy || raiser)) {
	shaderCompute(interactProgram, interactCs, [64, 1, 1]);
}

// ---- helpers ----

function near(a: float32, b: float32, tolerance: float32): boolean {
	return a - b <= tolerance && b - a <= tolerance;
}

function nearVec(a: Vec3f, b: Vec3f, tolerance: float32): boolean {
	return near(a.x, b.x, tolerance) && near(a.y, b.y, tolerance) && near(a.z, b.z, tolerance);
}

function pathOf(start: Vec3f, displacement: Vec3f, radius: float32): SweepPath {
	return { start, displacement, radius };
}

function collider(
	shape: ColliderShape, center: Vec3, extents: Vec3, end: Vec3, radius: float32, layer: int32,
): ParticleCollider {
	return { shape, center, extents, end, radius, layer };
}

function ball(x: float32, radius: float32, layer: int32): ParticleCollider {
	return collider(ColliderShape.Sphere, vec3(x, 0.0, 0.0), vec3(0.0, 0.0, 0.0), vec3(0.0, 0.0, 0.0), radius, layer);
}

function sdfAsset(mode: SdfCollision): ParticleSystemAsset {
	let a = ParticleSystemAsset.defaults();
	a.collision.enabled = true;
	a.collision.sdf = mode;
	return a;
}

function sdfHit(start: Vec3f, displacement: Vec3f, mode: SdfCollision): Contact {
	const a = sdfAsset(mode);
	const field = sphereField(vec3(0.0, 0.0, 0.0));
	return sweepSdf(
		pathOf(start, displacement, 0.1), field.texture, sdfRows(true, field), mode == SdfCollision.Solid ? 1.0 : -1.0,
	);
}

// ---- planes and colliders ----

test "a sweep stops at the first surface and names it by its place in the app's lists" {
	const colliders: Vec<ParticleCollider> = [ball(2.0, 0.5, 3), ball(6.0, 1.0, 0)];
	const planes: Vec<CollisionPlane> = [{ point: vec3(8.0, 0.0, 0.0), normal: vec3(-1.0, 0.0, 0.0) }];
	const path = pathOf(vec3f(0.0, 0.0, 0.0), vec3f(10.0, 0.0, 0.0), 0.5);
	const all = sweep(path, surfaceRows(planes, colliders, 0xFFFFFFFF));
	assert all.surface == 1 && near(all.fraction, 0.1, 1e-3) && nearVec(all.normal, vec3f(-1.0, 0.0, 0.0), 1e-3);
	const masked = sweep(path, surfaceRows(planes, colliders, 1));
	assert masked.surface == 2 && near(masked.fraction, 0.45, 1e-3);
	const plane = sweep(path, surfaceRows(planes, [], 1));
	assert plane.surface == 0 && near(plane.fraction, 0.75, 1e-6);
}

test "a box and a capsule keep a sphere its radius away, and one inside passes" {
	const box = [collider(ColliderShape.Box, vec3(3.0, 0.0, 0.0), vec3(1.0, 2.0, 2.0), vec3(0.0, 0.0, 0.0), 0.0, 0)];
	const rod = [collider(ColliderShape.Capsule, vec3(3.0, -1.0, 0.0), vec3(0.0, 0.0, 0.0), vec3(3.0, 1.0, 0.0), 0.5, 0)];
	const path = pathOf(vec3f(0.0, 0.5, 0.0), vec3f(4.0, 0.0, 0.0), 0.25);
	assert near(sweep(path, surfaceRows([], box, 1)).fraction, 1.75 / 4.0, 1e-3);
	assert near(sweep(path, surfaceRows([], rod, 1)).fraction, 2.25 / 4.0, 1e-3);
	const within = pathOf(vec3f(3.0, 0.0, 0.0), vec3f(4.0, 0.0, 0.0), 0.25);
	assert sweep(within, surfaceRows([], box, 1)).surface == SURFACE_NONE;
}

test "the velocity turns back by bounce and the particle leaves the contact by the rest of the step" {
	const path = pathOf(vec3f(0.0, 1.0, 0.0), vec3f(1.0, -2.0, 0.0), 0.0);
	const hit = sweep(path, surfaceRows([{ point: vec3(0.0, 0.0, 0.0), normal: vec3(0.0, 1.0, 0.0) }], [], 1));
	const v: Vec3f = vec3f(1.0, -2.0, 0.0);
	const before: SimParticle = { position: v, velocity: v, move: v, age: 0.0, lifetime: 2.0, pending: -1.0 };
	const after = collided(before, vec3f(0.0, 0.0, 0.0), path, hit, 1.0, vec3f(0.5, 0.0, 0.25), vec4f(0.0, 100.0, 0.0, 0.0));
	assert nearVec(after.velocity, vec3f(1.0, 1.0, 0.0), 1e-6);
	assert nearVec(after.position, vec3f(1.0, 0.5, 0.0), 1e-6) && near(after.age, 0.5, 1e-6);
	const slow = collided(before, vec3f(0.0, 0.0, 0.0), path, hit, 1.0, vec3f(0.5, 0.0, 0.0), vec4f(3.0, 100.0, 0.0, 0.0));
	assert slow.age == 2.0;
}

test "a trigger tells entering, leaving, holding and clear apart" {
	const bits = triggerBits(0b0110, 0b0011, 0b1111);
	assert bits.enter == 0b0100 && bits.exit == 0b0001 && bits.inside == 0b0110 && bits.outside == 0b1001;
	assert triggerKills(bits, vec4f(1.0, 0.0, 0.0, 0.0));
	assert !triggerKills(triggerBits(0, 0, 1), vec4f(1.0, 1.0, 1.0, 0.0));
}

// ---- fields ----

function field(shape: ForceFieldShape): ForceField {
	return {
		shape, position: vec3(0.0, 0.0, 0.0), startRange: 1.0, endRange: 3.0, length: 2.0,
		direction: vec3(4.0, 0.0, 0.0), gravity: 0.0, gravityFocus: 0.0, drag: 0.0, multiplyDragByParticleSize: false,
		multiplyDragByParticleVelocity: false, layer: 0,
	};
}

function forced(shape: ForceFieldShape, p: Vec3f): float32 {
	return throughForceField(vec3f(0.0, 0.0, 0.0), p, 1.0, forceFieldRows([field(shape)], 1)[0], 1.0, 0.5).x;
}

test "each force field shape ends where its own distance does and fades from startRange" {
	assert near(forced(ForceFieldShape.Sphere, vec3f(0.0, 0.5, 0.0)), 2.0, 1e-6);
	assert near(forced(ForceFieldShape.Sphere, vec3f(2.0, 0.0, 0.0)), 1.0, 1e-6);
	assert forced(ForceFieldShape.Sphere, vec3f(2.0, 2.0, 2.0)) == 0.0;
	assert near(forced(ForceFieldShape.Box, vec3f(2.0, 2.0, 2.0)), 1.0, 1e-6);
	assert forced(ForceFieldShape.Hemisphere, vec3f(0.0, -0.5, 0.0)) == 0.0;
	assert forced(ForceFieldShape.Cylinder, vec3f(0.0, 1.5, 0.0)) == 0.0;
	assert near(forced(ForceFieldShape.Cylinder, vec3f(2.0, 0.9, 0.0)), 1.0, 1e-6);
}

test "a vector field draws the velocity to its value, or adds it as a force" {
	const volume = twoWayField();
	let a = ParticleSystemAsset.defaults();
	a.vectorField.enabled = true;
	a.vectorField.intensity = 3.0;
	const relative = vectorFieldRows(a.vectorField, volume);
	const p: Vec3f = vec3f(-1.0, 0.0, 0.0);
	const at = vectorFieldPoint(p, relative);
	const texel = sampleVolume(volume.texture, at.xyz, true).xyz;
	assert nearVec(texel, vec3f(1.0, 0.5, 0.5), 1e-6);
	// The box is 4 wide, so a value of 1 along x is 4, times the intensity.
	assert nearVec(throughVectorField(vec3f(0.0, 2.0, 0.0), texel, relative, 0.5), vec3f(6.0, 1.0, 0.0), 1e-5);
	a.vectorField.relative = false;
	a.vectorField.conserveMagnitude = true;
	const absolute = vectorFieldRows(a.vectorField, volume);
	assert nearVec(throughVectorField(vec3f(0.0, 2.0, 0.0), texel, absolute, 0.5), vec3f(1.5, 2.0, 0.0), 1e-5);
	const beyond: Vec3f = vec3f(3.0, 0.0, 0.0);
	assert vectorFieldPoint(beyond, absolute).w == 1.0;
	assert nearVec(sampleVolume(volume.texture, vectorFieldPoint(beyond, absolute).xyz, true).xyz, texel, 1e-5);
	a.vectorField.closed = true;
	assert vectorFieldPoint(beyond, vectorFieldRows(a.vectorField, volume)).w == 0.0;
}

test "volume texels go to the GPU as halves" {
	const volume = twoWayField();
	const words = volumeWords(volume.texture);
	assert words.length as int32 == 4 && words[0] == 0x38003C00;
}

// ---- distance field ----

test "a march finds the distance field's surface and its normal, however long the step" {
	const hit = sdfHit(vec3f(-1.8, 0.0, 0.0), vec3f(8.0, 0.0, 0.0), SdfCollision.Solid);
	assert hit.surface == SURFACE_SDF && hit.meets;
	assert near(hit.fraction * 8.0, 0.7, FIELD_TOLERANCE) && nearVec(hit.normal, vec3f(-1.0, 0.0, 0.0), 0.02);
	const outside = sdfHit(vec3f(-6.0, 0.0, 0.0), vec3f(8.0, 0.0, 0.0), SdfCollision.Solid);
	assert outside.surface == SURFACE_SDF && near(outside.fraction * 8.0, 4.9, FIELD_TOLERANCE);
	assert sdfHit(vec3f(-1.8, 0.0, 0.0), vec3f(0.5, 0.0, 0.0), SdfCollision.Solid).surface == SURFACE_NONE;
	assert sdfHit(vec3f(-1.8, 1.5, 0.0), vec3f(3.6, 0.0, 0.0), SdfCollision.Solid).surface == SURFACE_NONE;
}

test "a particle inside a solid field is put on its surface, and one on its way out keeps its velocity" {
	const path = pathOf(vec3f(0.6, 0.0, 0.0), vec3f(0.1, 0.0, 0.0), 0.1);
	const hit = sdfHit(path.start, path.displacement, SdfCollision.Solid);
	assert hit.surface == SURFACE_SDF && hit.fraction == 0.0 && !hit.meets;
	assert near(contactPoint(path, hit).x, 1.1, FIELD_TOLERANCE);
	assert sdfHit(vec3f(0.6, 0.0, 0.0), vec3f(-0.1, 0.0, 0.0), SdfCollision.Solid).meets;
}

test "an inverted field holds a particle in" {
	const hit = sdfHit(vec3f(0.0, 0.0, 0.0), vec3f(0.0, 3.0, 0.0), SdfCollision.Inverted);
	assert hit.surface == SURFACE_SDF && hit.meets;
	assert near(hit.fraction * 3.0, 0.9, FIELD_TOLERANCE) && nearVec(hit.normal, vec3f(0.0, -1.0, 0.0), 0.02);
}

// ---- depth buffer ----

const SCREEN: int32 = 64;
const NEAR_PLANE: float32 = 0.5;
const FAR_PLANE: float32 = 100.0;

// A camera at the origin that looks along +z, its half field of view 45 degrees or its half height 8.
function looking(orthographic: boolean): DepthCamera {
	let m: Mat4 = identity();
	const span: float32 = FAR_PLANE - NEAR_PLANE;
	if (orthographic) {
		m.m11 = 0.125;
		m.m22 = 0.125;
		m.m33 = 1.0 / span;
		m.m43 = -NEAR_PLANE / span;
	} else {
		m.m33 = FAR_PLANE / span;
		m.m43 = -NEAR_PLANE * FAR_PLANE / span;
		m.m34 = 1.0;
		m.m44 = 0.0;
	}
	return {
		toClip: m, eye: vec3(0.0, 0.0, 0.0), forward: vec3(0.0, 0.0, 1.0), orthographic, width: SCREEN, height: SCREEN,
		originTopLeft: true, depthZeroToOne: true,
	};
}

// The buffer of a wall whose depth is 10 plus `slope` times x.
function wall(camera: DepthCamera, slope: float32): Texture2d {
	let texels: float32[] = [];
	const m: Mat4 = camera.toClip;
	for (let i = 0; i < SCREEN * SCREEN; i++) {
		const x: float32 = (((i % SCREEN) as float32) + 0.5) / (SCREEN as float32) * 2.0 - 1.0;
		const z: float32 = camera.orthographic ? 10.0 + slope * x / m.m11 : 10.0 / (1.0 - slope * x);
		texels.push((z * m.m33 + m.m43) / (z * m.m34 + m.m44));
		for (let c = 0; c < 3; c++) { texels.push(0.0); }
	}
	return { width: SCREEN, height: SCREEN, texels };
}

function depthHit(camera: DepthCamera, slope: float32, path: SweepPath, thickness: float32): Contact {
	const buffer = wall(camera, slope);
	const rows = depthRows(camera, thickness);
	let q: DepthSweep = depthSweep(path, rows);
	for (let k = 0; k < DEPTH_READS && q.read < 5; k++) {
		q = depthRead(q, textureLoad(buffer, q.texel, 0).x, path, rows);
	}
	return depthContact(q, path);
}

test "a particle meets the surface the camera drew, its radius before it" {
	for (const orthographic of [false, true]) {
		const path = pathOf(vec3f(1.0, 1.0, 8.0), vec3f(0.0, 0.0, 4.0), 0.5);
		const hit = depthHit(looking(orthographic), 0.0, path, -1.0);
		assert hit.surface == SURFACE_DEPTH && hit.meets;
		assert near(contactPoint(path, hit).z, 9.5, 0.01) && nearVec(hit.normal, vec3f(0.0, 0.0, -1.0), 0.01);
		const short = pathOf(vec3f(1.0, 1.0, 5.0), vec3f(0.0, 0.0, 2.0), 0.5);
		assert depthHit(looking(orthographic), 0.0, short, -1.0).surface == SURFACE_NONE;
		const tilted = depthHit(looking(orthographic), 0.5, path, -1.0);
		assert nearVec(tilted.normal, vec3f(0.4472, 0.0, -0.8944), 0.03);
	}
}

test "one behind the surface comes back to it, one past its thickness or off the screen does not" {
	const behind = pathOf(vec3f(0.0, 0.0, 12.0), vec3f(0.0, 0.0, 1.0), 0.5);
	const hit = depthHit(looking(false), 0.0, behind, -1.0);
	assert hit.surface == SURFACE_DEPTH && hit.fraction == 0.0 && near(contactPoint(behind, hit).z, 9.5, 0.01);
	assert depthHit(looking(false), 0.0, behind, 1.0).surface == SURFACE_NONE;
	const beside = pathOf(vec3f(20.0, 0.0, 9.0), vec3f(0.0, 0.0, 4.0), 0.5);
	assert depthHit(looking(false), 0.0, beside, -1.0).surface == SURFACE_NONE;
}

// ---- the CPU target ----

const STEP: float64 = 1.0 / 60.0;

function single(speed: float32): ParticleSystemAsset {
	let a = ParticleSystemAsset.defaults();
	a.simTarget = SimTarget.Cpu;
	a.main.duration = 100.0;
	a.main.startLifetime = constantCurve(100.0);
	a.main.startSpeed = constantCurve(speed);
	a.main.startSizeX = constantCurve(0.2);
	a.shape.enabled = false;
	a.emission.rateOverTime = constantCurve(0.0);
	a.emission.bursts = [{ time: 0.0, count: constantCurve(1.0), cycleCount: 1, repeatInterval: 0.01, probability: 1.0 }];
	return a;
}

function madeOf(asset: ParticleSystemAsset): ParticleSystem {
	const made = ParticleSystem.create(asset, 7);
	if (!made.ok) { unreachable; }
	let sys = made.value;
	sys.clock.fixedStep = STEP;
	return sys;
}

function frames(ref sys: ParticleSystem, count: int32): void {
	for (let k = 0; k < count; k++) {
		const done = updateSystem(sys, STEP, identity());
		if (!done.ok) { unreachable; }
	}
	if (sys.count != 1) { unreachable; }
}

function placeOf(sys: ParticleSystem): Vec3f {
	return vec3f(sys.data[POS_X * sys.stride], sys.data[POS_Y * sys.stride], sys.data[POS_Z * sys.stride]);
}

function speedOf(sys: ParticleSystem): Vec3f {
	return vec3f(sys.data[VEL_X * sys.stride], sys.data[VEL_Y * sys.stride], sys.data[VEL_Z * sys.stride]);
}

test "conforming particles settle on the sphere and on the distance field's surface" {
	let a = single(1.0);
	a.conformToSphere.enabled = true;
	a.conformToSphere.center = vec3(0.0, 0.0, 4.0);
	let onSphere = madeOf(a);
	playSystem(onSphere, identity());
	frames(onSphere, 300);
	assert near(length(placeOf(onSphere) - vec3f(0.0, 0.0, 4.0)), 1.0, 0.05);
	let b = single(1.0);
	b.conformToSdf.enabled = true;
	let onField = madeOf(b);
	onField.distanceField = sphereField(vec3(0.0, 0.0, 4.0));
	playSystem(onField, identity());
	frames(onField, 300);
	assert near(length(placeOf(onField) - vec3f(0.0, 0.0, 4.0)), 1.0, 0.1);
}

test "a particle bounces off a distance field and follows a vector field on the CPU target" {
	let a = single(3.0);
	a.collision.enabled = true;
	a.collision.sdf = SdfCollision.Solid;
	let bounced = madeOf(a);
	bounced.distanceField = sphereField(vec3(0.0, 0.0, 4.0));
	playSystem(bounced, identity());
	frames(bounced, 90);
	assert speedOf(bounced).z < -2.9 && placeOf(bounced).z < 2.9;
	let b = single(0.0);
	b.main.simulationSpace = SimulationSpace.World;
	b.vectorField.enabled = true;
	b.vectorField.conserveMagnitude = true;
	b.vectorField.drag = 100.0;
	let carried = madeOf(b);
	carried.vectorField = twoWayField();
	carried.vectorField.position = vec3(1.0, 0.0, 0.0);
	playSystem(carried, identity());
	frames(carried, 2);
	assert nearVec(speedOf(carried), vec3f(1.0, 0.0, 0.0), 0.05);
}

test "a module whose texture or target is missing is refused by name" {
	let a = single(1.0);
	a.vectorField.enabled = true;
	let unplaced = madeOf(a);
	playSystem(unplaced, identity());
	const done = updateSystem(unplaced, STEP, identity());
	assert !done.ok && done.error == ParticleSystemError.MissingVolume;
	let b = single(1.0);
	b.collision.enabled = true;
	b.collision.depth = true;
	const made = ParticleSystem.create(b, 7);
	assert !made.ok && made.error == ParticleSystemError.CpuTargetCannotRun;
}

// ---- the tables ----

test "a table past its size is refused with the count" {
	let a = ParticleSystemAsset.defaults();
	a.collision.enabled = true;
	for (let k = 0; k <= COLLIDER_TABLE_SURFACES; k++) {
		a.collision.planes.push({ point: vec3(0.0, 0.0, 0.0), normal: vec3(0.0, 1.0, 0.0) });
	}
	const table = colliderTable(a, []);
	assert !table.ok && table.error.includes("33 surfaces");
}

// Everything on at once: the kernel over the packed tables against the CPU target's loops.
test "the kernel over the tables gives what the CPU loops give" {
	let a = ParticleSystemAsset.defaults();
	a.externalForces.enabled = true;
	a.vectorField.enabled = true;
	a.conformToSphere.enabled = true;
	a.conformToSdf.enabled = true;
	a.collision.enabled = true;
	a.collision.sdf = SdfCollision.Solid;
	a.collision.planes = [{ point: vec3(0.0, -1.5, 0.0), normal: vec3(0.0, 1.0, 0.0) }];
	a.trigger.enabled = true;
	a.trigger.colliders = [ball(-3.0, 1.5, 0)];
	const fields: Vec<ForceField> = [field(ForceFieldShape.Sphere), field(ForceFieldShape.Box)];
	const flow = twoWayField();
	const solid = sphereField(vec3(0.0, 0.0, 0.0));
	const colliders = colliderTable(a, []);
	const pushes = fieldTable(a, fields, vectorFieldRows(a.vectorField, flow), sdfRows(true, solid));
	assert colliders.ok && pushes.ok;
	const camera = looking(false);
	let view = depthRows(camera, -1.0);
	view.viewScreen.x = 0.0;
	const forces = forceFieldRows(fields, 0xFFFFFFFF);
	const surfaces = surfaceRows(a.collision.planes, [], 1);
	const sdf = sdfRows(true, solid);
	const flowRows = vectorFieldRows(a.vectorField, flow);
	let hits: int32 = 0;
	let kills: int32 = 0;
	for (let i = 0; i < 64; i++) {
		const t: float32 = i as float32;
		const start: Vec3f = vec3f((t % 8.0) - 4.0, ((t / 8.0) as int32) as float32 * 0.5 - 1.0, 0.3);
		const velocity: Vec3f = vec3f(3.0 - (t % 5.0) * 1.5, -4.0, 0.5);
		const cells: Cell[] = [{
			position: vec4f(start.x, start.y, start.z, 0.0), velocity: vec4f(velocity.x, velocity.y, velocity.z, 0.0),
			met: vec4f(0.0, 0.0, 0.0, 0.0),
		}];
		interactCs({ id: { x: 0, y: 0, z: 0 } }, {
			colliders: colliders.value, fields: pushes.value, view, cells, vectorField: flow.texture,
			distanceField: solid.texture, sceneDepth: { width: 0, height: 0, texels: [] },
			repeats: { nearest: false, wrap: Wrap.Repeat }, held: { nearest: false, wrap: Wrap.Clamp },
		});
		let v: Vec3f = velocity;
		for (const f of forces) { v = throughForceField(v, start, SIZE, f, 1.0, DT); }
		const at = vectorFieldPoint(start, flowRows);
		v = throughVectorField(v, sampleVolume(flow.texture, at.xyz, true).xyz, flowRows, DT);
		v = conformToSphere(v, start, vec4f(0.0, 0.0, 0.0, 1.0), spherePull(a.conformToSphere), DT);
		v = conformToSdf(v, start, sdfTexels(start, solid.texture, sdf), sdf, vec4f(5.0, 20.0, 0.1, 50.0), DT);
		const path = pathOf(start, v * DT, SIZE * 0.5);
		const hit = nearer(sweep(path, surfaces), sweepSdf(path, solid.texture, sdf, 1.0));
		assert cells[0].met.x == hit.surface as float32;
		if (hit.surface != SURFACE_NONE) { hits = hits + 1; }
		if (cells[0].met.y == 1.0) { kills = kills + 1; }
		let p: SimParticle = { position: start + v * DT, velocity: v, move: v, age: 0.0, lifetime: 1.0, pending: -1.0 };
		if (hit.surface != SURFACE_NONE) {
			p = collided(p, vec3f(0.0, 0.0, 0.0), path, hit, DT, vec3f(0.5, 0.0, 0.0), colliders.value.surfaceResponse);
		}
		assert nearVec(cells[0].position.xyz, p.position, 1e-3) && nearVec(cells[0].velocity.xyz, p.velocity, 1e-3);
	}
	assert hits > 8 && hits < 64 && kills > 0 && kills < 64;
}
