// What the simulation meets and is pushed by (docs/PARTICLES-SIM.md §3, §5.5), packed from the asset
// and what the app placed into the rows collisionBlock.ms and fieldBlock.ms read, and the CPU target's
// loops over them. The CPU target takes any number of surfaces and fields, the GPU's tables a fixed one.

import {
	Mat4, Vec3, inverse, inverseAffine, rotationX, rotationY, rotationZ, scaling, translation,
} from "../math/math3d";
import {
	CollisionModule, ConformToSdfModule, ConformToSphereModule, CollisionPlane, CollisionType, ColliderShape, ForceField, ForceFieldShape, ParticleCollider,
	ParticleSystemAsset, ParticleVolume, SdfCollision, ShapeType, TriggerAction, TriggerModule, VectorFieldModule,
} from "./asset";
import {
	COLLIDER_TABLE_SURFACES, ColliderTable, Contact, DepthRows, SDF_READS, SURFACE_BALL, SURFACE_BOX, SURFACE_PLANE,
	SweepPath, landed, noContact, sdfContact, sdfRead, sdfSweep, sweepSurface, withOverlap,
} from "./collisionBlock";
import {
	FIELD_BALL, FIELD_BOX, FIELD_CYLINDER, FIELD_HEMISPHERE, FIELD_TABLE_FIELDS, FieldTable, ForceFieldRows, SdfRows,
	VectorFieldRows, sdfPoint, sdfTap,
} from "./fieldBlock";
import { DepthCamera } from "./sceneDepth";
import { AxisRows, axisRows } from "./spawnRun";
import { Texture3d, Vec3f, Vec4f, abs, floor, max, pack2x16float, vec2f, vec3f, vec4f } from "../shader/std";

const DEGREE: float32 = 0.017453292519943295;

// Trigger bits a float32 column holds exactly.
export const MAX_GPU_TRIGGER_COLLIDERS: int32 = 24;

const ZERO_ROW: Vec4f = { x: 0.0, y: 0.0, z: 0.0, w: 0.0 };

function xyzw(v: Vec3, w: float32): Vec4f { return vec4f(v.x, v.y, v.z, w); }
function flag(on: boolean): float32 { return on ? 1.0 : 0.0; }

function tagged(id: int32, kind: float32): float32 { return (id * 4) as float32 + kind; }

function inMask(mask: uint32, layer: int32): boolean {
	return (mask & ((1 as uint32) << (layer as uint32))) != 0;
}

function putCollider(ref rows: Vec<Vec4f>, c: ParticleCollider, id: int32): void {
	const ball: float32 = tagged(id, SURFACE_BALL);
	const pair: Vec4f[2] = match (c.shape) {
		ColliderShape.Sphere => [xyzw(c.center, ball), vec4f(0.0, 0.0, 0.0, c.radius)],
		ColliderShape.Box => [xyzw(c.center, tagged(id, SURFACE_BOX)), xyzw(c.extents, 0.0)],
		ColliderShape.Capsule => [xyzw(c.center, ball), xyzw(c.end - c.center, c.radius)],
	};
	rows.push(pair[0]);
	rows.push(pair[1]);
}

// The planes, then the colliders whose layer `mask` holds, each known by its place in the two lists.
export function surfaceRows(
	planes: Readonly<Span<CollisionPlane>>, colliders: Readonly<Span<ParticleCollider>>, mask: uint32,
): Vec<Vec4f> {
	let rows: Vec<Vec4f> = [];
	for (let k = 0; k < (planes.length as int32); k++) {
		rows.push(xyzw(planes[k].point, tagged(k, SURFACE_PLANE)));
		rows.push(xyzw(planes[k].normal, 0.0));
	}
	for (let k = 0; k < (colliders.length as int32); k++) {
		if (inMask(mask, colliders[k].layer)) { putCollider(rows, colliders[k], planes.length as int32 + k); }
	}
	return rows;
}

// Every collider, each known by its place.
export function colliderRows(colliders: Readonly<Span<ParticleCollider>>): Vec<Vec4f> {
	let rows: Vec<Vec4f> = [];
	for (let k = 0; k < (colliders.length as int32); k++) { putCollider(rows, colliders[k], k); }
	return rows;
}

// The first surface on the path.
export function sweep(path: SweepPath, rows: Readonly<Span<Vec4f>>): Contact {
	let best: Contact = noContact();
	for (let k = 0; k * 2 < (rows.length as int32); k++) {
		best = sweepSurface(best, k, rows[k * 2], rows[k * 2 + 1], path);
	}
	if (best.surface < 0) { return best; }
	const at: int32 = best.surface * 2;
	return landed(best, rows[at], rows[at + 1], path);
}

// Which surfaces a sphere of `radius` at `p` overlaps, one bit each in their order.
export function overlaps(p: Vec3f, radius: float32, rows: Readonly<Span<Vec4f>>): uint32 {
	let inside: uint32 = 0;
	for (let k = 0; k * 2 < (rows.length as int32); k++) {
		inside = withOverlap(inside, k, rows[k * 2], rows[k * 2 + 1], p, radius);
	}
	return inside;
}

export function sdfSide(collision: SdfCollision): float32 {
	return match (collision) {
		SdfCollision.None => 0.0,
		SdfCollision.Solid => 1.0,
		SdfCollision.Inverted => -1.0,
	};
}

// What the update kernel collides with this step, or why the table does not hold it.
export function colliderTable(
	asset: Borrow<ParticleSystemAsset>, colliders: Readonly<Span<ParticleCollider>>,
): Result<ColliderTable, string> {
	const c: Borrow<CollisionModule> = asset.collision;
	const t: Borrow<TriggerModule> = asset.trigger;
	const met: Readonly<Span<ParticleCollider>> = c.collisionType == CollisionType.World ? colliders : [];
	let rows: Vec<Vec4f> = [];
	if (c.enabled) { rows = surfaceRows(c.planes, met, c.collidesWith); }
	const swept: int32 = rows.length as int32 / 2;
	const triggers: int32 = t.enabled ? t.colliders.length as int32 : 0;
	if (triggers > MAX_GPU_TRIGGER_COLLIDERS) {
		return Result.err(`trigger.colliders has ${triggers} colliders, past the GPU target's ${MAX_GPU_TRIGGER_COLLIDERS}`);
	}
	if (swept + triggers > COLLIDER_TABLE_SURFACES) {
		return Result.err(
			`collision and trigger have ${swept + triggers} surfaces, past the GPU table's ${COLLIDER_TABLE_SURFACES}`,
		);
	}
	if (t.enabled) {
		for (const row of colliderRows(t.colliders)) { rows.push(row); }
	}
	let table: ColliderTable = {
		surfaceCounts: vec4f(swept as float32, triggers as float32, c.radiusScale * 0.5, t.radiusScale * 0.5),
		surfaceResponse: vec4f(c.minKillSpeed, c.maxKillSpeed, flag(asset.space2D), c.enabled ? sdfSide(c.sdf) : 0.0),
		triggerKill: vec4f(
			flag(t.enter == TriggerAction.Kill), flag(t.exit == TriggerAction.Kill),
			flag(t.inside == TriggerAction.Kill), flag(t.outside == TriggerAction.Kill),
		),
		surfaceRows: [],
	};
	for (let k = 0; k < (rows.length as int32); k++) { table.surfaceRows[k] = rows[k]; }
	return Result.ok(table);
}

// ---- fields ----

function fieldKind(shape: ForceFieldShape): float32 {
	return match (shape) {
		ForceFieldShape.Sphere => FIELD_BALL,
		ForceFieldShape.Hemisphere => FIELD_HEMISPHERE,
		ForceFieldShape.Cylinder => FIELD_CYLINDER,
		ForceFieldShape.Box => FIELD_BOX,
	};
}

function forceFieldRow(f: ForceField): ForceFieldRows {
	return {
		at: xyzw(f.position, fieldKind(f.shape)), push: xyzw(f.direction, f.gravity),
		range: vec4f(f.startRange, f.endRange, f.length * 0.5, f.endRange * f.gravityFocus),
		drag: vec4f(f.drag, flag(f.multiplyDragByParticleSize), flag(f.multiplyDragByParticleVelocity), 0.0),
	};
}

// The fields whose layer the External Forces module's influenceMask holds, in the app's order.
export function forceFieldRows(fields: Readonly<Span<ForceField>>, mask: uint32): Vec<ForceFieldRows> {
	let rows: Vec<ForceFieldRows> = [];
	for (let k = 0; k < (fields.length as int32); k++) {
		if (inMask(mask, fields[k].layer)) { rows.push(forceFieldRow(fields[k])); }
	}
	return rows;
}

function boxMatrix(position: Vec3, rotation: Vec3, scale: Vec3): Mat4 {
	return scaling(scale.x, scale.y, scale.z) * rotationZ(rotation.z * DEGREE)
		* rotationX(rotation.x * DEGREE) * rotationY(rotation.y * DEGREE)
		* translation(position.x, position.y, position.z);
}

// The rows of the vector field, 0 when its module is off.
export function vectorFieldRows(m: VectorFieldModule, v: Borrow<ParticleVolume>): VectorFieldRows {
	if (!m.enabled) {
		return {
			intoFieldX: ZERO_ROW, intoFieldY: ZERO_ROW, intoFieldZ: ZERO_ROW,
			outOfFieldX: ZERO_ROW, outOfFieldY: ZERO_ROW, outOfFieldZ: ZERO_ROW, decode: ZERO_ROW,
		};
	}
	const box: Mat4 = boxMatrix(v.position, v.rotation, v.scale);
	const into: AxisRows = axisRows(box.inverseAffine());
	const out: AxisRows = axisRows(box);
	const drag: float32 = m.relative ? m.drag : -1.0;
	const scale: float32 = m.unsignedNormalized ? 2.0 : 1.0;
	return {
		intoFieldX: into.x, intoFieldY: into.y, intoFieldZ: into.z,
		outOfFieldX: vec4f(out.x.x, out.x.y, out.x.z, m.intensity),
		outOfFieldY: vec4f(out.y.x, out.y.y, out.y.z, drag),
		outOfFieldZ: vec4f(out.z.x, out.z.y, out.z.z, flag(m.conserveMagnitude)),
		decode: vec4f(scale, 1.0 - scale, flag(m.closed), 0.0),
	};
}

// The rows of the distance field, 0 when no module `reads` it (readsDistanceField).
export function sdfRows(reads: boolean, v: Borrow<ParticleVolume>): SdfRows {
	if (!reads) {
		return { toX: ZERO_ROW, toY: ZERO_ROW, toZ: ZERO_ROW, size: ZERO_ROW, center: ZERO_ROW };
	}
	const into: AxisRows = axisRows(boxMatrix(v.position, v.rotation, v.scale).inverseAffine());
	const side: Vec3f = abs(vec3f(v.scale.x, v.scale.y, v.scale.z));
	const longest: float32 = max(side.x, max(side.y, side.z));
	const texels: int32 = Math.max(v.texture.width, Math.max(v.texture.height, v.texture.depth));
	return {
		toX: into.x, toY: into.y, toZ: into.z, size: vec4f(side.x, side.y, side.z, longest / (texels as float32)),
		center: xyzw(v.position, longest),
	};
}

export function conformSphere(s: ConformToSphereModule): Vec4f {
	return xyzw(s.center, s.radius);
}

export function spherePull(s: ConformToSphereModule): Vec4f {
	return vec4f(s.attractionSpeed, s.attractionForce, s.stickDistance, s.stickForce);
}

export function sdfPull(s: ConformToSdfModule): Vec4f {
	return vec4f(s.attractionSpeed, s.attractionForce, s.stickDistance, s.stickForce);
}

export function readsDistanceField(asset: ParticleSystemAsset): boolean {
	return asset.conformToSdf.enabled || (asset.collision.enabled && asset.collision.sdf != SdfCollision.None)
		|| (asset.shape.enabled && asset.shape.shapeType == ShapeType.DistanceField);
}

function holds(v: ParticleVolume): boolean {
	const texels: int32 = v.texture.width * v.texture.height * v.texture.depth * 4;
	return v.texture.width > 0 && v.texture.height > 0 && texels > 0 && (v.texture.texels.length as int32) == texels
		&& v.scale.x != 0.0 && v.scale.y != 0.0 && v.scale.z != 0.0;
}

// Whether the app placed the volumes the asset's modules read.
export function volumesPlaced(
	asset: ParticleSystemAsset, vectorField: ParticleVolume, distanceField: ParticleVolume,
): boolean {
	return (!asset.vectorField.enabled || holds(vectorField)) && (!readsDistanceField(asset) || holds(distanceField));
}

// What pushes the update kernel's particles this step, or why the table does not hold it.
export function fieldTable(
	asset: Borrow<ParticleSystemAsset>, fields: Readonly<Span<ForceField>>, v: VectorFieldRows, s: SdfRows,
): Result<FieldTable, string> {
	let forces: Vec<ForceFieldRows> = [];
	if (asset.externalForces.enabled) { forces = forceFieldRows(fields, asset.externalForces.influenceMask); }
	const count: int32 = forces.length as int32;
	if (count > FIELD_TABLE_FIELDS) {
		return Result.err(`externalForces has ${count} force fields, past the GPU table's ${FIELD_TABLE_FIELDS}`);
	}
	let table: FieldTable = {
		fieldCounts: vec4f(
			count as float32, flag(asset.vectorField.enabled), flag(asset.conformToSphere.enabled),
			flag(asset.conformToSdf.enabled),
		),
		intoFieldX: v.intoFieldX, intoFieldY: v.intoFieldY, intoFieldZ: v.intoFieldZ,
		outOfFieldX: v.outOfFieldX, outOfFieldY: v.outOfFieldY, outOfFieldZ: v.outOfFieldZ, fieldDecode: v.decode,
		sphere: conformSphere(asset.conformToSphere), spherePull: spherePull(asset.conformToSphere),
		sdfPull: sdfPull(asset.conformToSdf), sdfX: s.toX, sdfY: s.toY, sdfZ: s.toZ, sdfSize: s.size, sdfCenter: s.center,
		fieldRows: [],
	};
	for (let k = 0; k < count; k++) {
		table.fieldRows[k * 4] = forces[k].at;
		table.fieldRows[k * 4 + 1] = forces[k].push;
		table.fieldRows[k * 4 + 2] = forces[k].range;
		table.fieldRows[k * 4 + 3] = forces[k].drag;
	}
	return Result.ok(table);
}

// ---- volumes on the CPU ----

struct Bracket {
	low: int32;
	high: int32;
	share: float32;
}

function bracket(u: float32, size: int32, repeats: boolean): Bracket {
	const at: float32 = u * (size as float32) - 0.5;
	const whole: float32 = floor(at);
	const low: int32 = whole as int32;
	const last: int32 = size - 1;
	if (repeats) {
		const first: int32 = ((low % size) + size) % size;
		return { low: first, high: (first + 1) % size, share: at - whole };
	}
	return {
		low: low < 0 ? 0 : (low > last ? last : low), high: low + 1 < 0 ? 0 : (low + 1 > last ? last : low + 1),
		share: at - whole,
	};
}

// The texel a linear sampler gives at `at`, its edge held or repeated. The shader library's own
// sampling of a Texture3d copies both slices it reads, a whole image a particle.
export function sampleVolume(t: Texture3d, at: Vec3f, repeats: boolean): Vec4f {
	const x: Bracket = bracket(at.x, t.width, repeats);
	const y: Bracket = bracket(at.y, t.height, repeats);
	const z: Bracket = bracket(at.z, t.depth, repeats);
	let sum: Vec4f = vec4f(0.0, 0.0, 0.0, 0.0);
	for (let corner = 0; corner < 8; corner++) {
		const right: boolean = corner % 2 == 1;
		const down: boolean = (corner / 2) % 2 == 1;
		const deep: boolean = corner / 4 == 1;
		const weight: float32 = (right ? x.share : 1.0 - x.share) * (down ? y.share : 1.0 - y.share)
			* (deep ? z.share : 1.0 - z.share);
		const row: int32 = (deep ? z.high : z.low) * t.height + (down ? y.high : y.low);
		const first: int32 = (row * t.width + (right ? x.high : x.low)) * 4;
		sum = vec4f(
			sum.x + t.texels[first] * weight, sum.y + t.texels[first + 1] * weight, sum.z + t.texels[first + 2] * weight,
			sum.w + t.texels[first + 3] * weight,
		);
	}
	return sum;
}

// sdfRead over the CPU's texels until nothing is left to read.
export function sweepSdf(path: SweepPath, t: Texture3d, f: SdfRows, side: float32): Contact {
	let q = sdfSweep(path);
	for (let k = 0; k < SDF_READS && q.read < 6; k++) {
		q = sdfRead(q, sampleVolume(t, sdfPoint(q.at, f).xyz, false).x, f, side, path);
	}
	return sdfContact(q, path);
}

// The four texels conformToSdf reads.
export function sdfTexels(p: Vec3f, t: Texture3d, f: SdfRows): Vec4f {
	const at: Vec4f = sdfPoint(p, f);
	return vec4f(
		sampleVolume(t, sdfTap(at, 0), false).x, sampleVolume(t, sdfTap(at, 1), false).x,
		sampleVolume(t, sdfTap(at, 2), false).x, sampleVolume(t, sdfTap(at, 3), false).x,
	);
}

// The texels as an Rgba16f image holds them, two words each: WebGPU filters no 32-bit float texture
// without a feature.
export function volumeWords(t: Borrow<Texture3d>): Vec<uint32> {
	let words: Vec<uint32> = [];
	for (let k = 0; k * 2 < (t.texels.length as int32); k++) {
		words.push(pack2x16float(vec2f(t.texels[k * 2], t.texels[k * 2 + 1])));
	}
	return words;
}

// ---- depth buffer ----

export function depthRows(camera: DepthCamera, thickness: float32): DepthRows {
	const w: float32 = camera.width as float32;
	const h: float32 = camera.height as float32;
	const deep: float32 = camera.depthZeroToOne ? 1.0 : 0.5;
	const beside: float32 = camera.orthographic ? 32.0 : 2.0;
	const toPixel: Mat4 = camera.toClip
		* scaling(w * 0.5, camera.originTopLeft ? -h * 0.5 : h * 0.5, deep) * translation(w * 0.5, h * 0.5, 1.0 - deep);
	const back: Mat4 = toPixel.inverse();
	const there: AxisRows = axisRows(toPixel);
	const here: AxisRows = axisRows(back);
	return {
		toPixelX: there.x, toPixelY: there.y,
		toPixelW: vec4f(toPixel.m14, toPixel.m24, toPixel.m34, toPixel.m44),
		toSimX: here.x, toSimY: here.y, toSimZ: here.z, toSimW: vec4f(back.m14, back.m24, back.m34, back.m44),
		viewEye: xyzw(camera.eye, flag(camera.orthographic)),
		viewForward: xyzw(camera.forward, -camera.forward.dot(camera.eye)),
		viewScreen: vec4f(w, h, thickness, beside),
	};
}

// The first part of `asset` the CPU target does not run, or "" when it runs all of it.
export function cpuSimGap(asset: Borrow<ParticleSystemAsset>): string {
	if (asset.collision.enabled && asset.collision.depth) { return "collision.depth, which reads the GPU's depth buffer"; }
	return asset.shape.enabled && asset.shape.shapeType == ShapeType.SceneDepth ?
		"ShapeType.SceneDepth, which reads the GPU's depth buffer" : "";
}
