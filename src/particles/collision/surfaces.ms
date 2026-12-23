import { Vec3 } from "../../math/math3d";
import {
	CollisionModule, CollisionPlane, CollisionType, ColliderShape, ParticleCollider,
	ParticleSystemAsset, SdfCollision, TriggerAction, TriggerModule,
} from "../asset";
import {
	COLLIDER_TABLE_SURFACES, ColliderTable, Contact, SURFACE_BALL, SURFACE_BOX, SURFACE_PLANE,
	SweepPath, landed, noContact, sweepSurface, withOverlap,
} from "../collisionBlock";
import { flag } from "../simTables";
import { Vec3f, Vec4f, vec4f } from "../../shader/std";
import { xyzw, inMask } from "./rows";

// Trigger bits a float32 column holds exactly.
export const MAX_GPU_TRIGGER_COLLIDERS: int32 = 24;

function tagged(id: int32, kind: float32): float32 { return (id * 4) as float32 + kind; }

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

// The planes, then the colliders whose layer `mask` holds, each known by its place in the two
// lists.
export function surfaceRows(
	planes: Readonly<Span<CollisionPlane>>, colliders: Readonly<Span<ParticleCollider>>,
	mask: uint32,
): Vec<Vec4f> {
	let rows: Vec<Vec4f> = [];
	for (let k = 0; k < (planes.length as int32); k++) {
		rows.push(xyzw(planes[k].point, tagged(k, SURFACE_PLANE)));
		rows.push(xyzw(planes[k].normal, 0.0));
	}
	for (let k = 0; k < (colliders.length as int32); k++) {
		if (inMask(mask, colliders[k].layer)) {
			putCollider(rows, colliders[k], planes.length as int32 + k);
		}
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
	const met: Readonly<Span<ParticleCollider>> =
		c.collisionType == CollisionType.World ? colliders : [];
	let rows: Vec<Vec4f> = [];
	if (c.enabled) { rows = surfaceRows(c.planes, met, c.collidesWith); }
	const swept: int32 = rows.length as int32 / 2;
	const triggers: int32 = t.enabled ? t.colliders.length as int32 : 0;
	if (triggers > MAX_GPU_TRIGGER_COLLIDERS) {
		return Result.err(
			`trigger.colliders has ${triggers} colliders, `
				+ `past the GPU target's ${MAX_GPU_TRIGGER_COLLIDERS}`,
		);
	}
	if (swept + triggers > COLLIDER_TABLE_SURFACES) {
		return Result.err(
			`collision and trigger have ${swept + triggers} surfaces, `
				+ `past the GPU table's ${COLLIDER_TABLE_SURFACES}`,
		);
	}
	if (t.enabled) {
		for (const row of colliderRows(t.colliders)) { rows.push(row); }
	}
	let table: ColliderTable = {
		surfaceCounts: vec4f(
			swept as float32, triggers as float32, c.radiusScale * 0.5, t.radiusScale * 0.5,
		),
		surfaceResponse: vec4f(
			c.minKillSpeed, c.maxKillSpeed, flag(asset.space2D), c.enabled ? sdfSide(c.sdf) : 0.0,
		),
		triggerKill: vec4f(
			flag(t.enter == TriggerAction.Kill), flag(t.exit == TriggerAction.Kill),
			flag(t.inside == TriggerAction.Kill), flag(t.outside == TriggerAction.Kill),
		),
		surfaceRows: [],
	};
	for (let k = 0; k < (rows.length as int32); k++) { table.surfaceRows[k] = rows[k]; }
	return Result.ok(table);
}
