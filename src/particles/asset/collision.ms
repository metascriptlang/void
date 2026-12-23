import { Vec3 } from "../../math/math3d";
import { MinMaxCurve } from "../curve";
import { one, zero } from "./values";

export enum CollisionType {
	Planes,
	World,
}

export enum CollisionMode {
	Collision3D,
	Collision2D,
}

// A plane through `point` facing `normal`; particles live on the side the normal points to.
export struct CollisionPlane {
	point: Vec3;
	normal: Vec3;
}

export enum ColliderShape {
	Sphere,
	Box,
	Capsule,
}

// An analytic collider of the particle world (Godot's particle colliders; capsule is an addition).
// A box is centred on `center` with half-extents `extents`; a capsule runs from `center` to `end`.
export struct ParticleCollider {
	shape: ColliderShape;
	center: Vec3;
	extents: Vec3;
	end: Vec3;
	radius: float32;
	layer: int32;
}

// VFX Graph's collider mode: particles stay out of a distance field's inside, or in it.
export enum SdfCollision {
	None,
	Solid,
	Inverted,
}

// `sdf` collides with ParticleSystem.distanceField, `depth` with what the camera drew, its surfaces
// `depthThickness` deep or, below 0, without a far side. Both take this module's response.
export struct CollisionModule {
	enabled: boolean;
	collisionType: CollisionType;
	mode: CollisionMode;
	planes: Vec<CollisionPlane>;
	dampen: MinMaxCurve;
	bounce: MinMaxCurve;
	lifetimeLoss: MinMaxCurve;
	minKillSpeed: float32;
	maxKillSpeed: float32;
	radiusScale: float32;
	collidesWith: uint32;
	sendCollisionMessages: boolean;
	sdf: SdfCollision;
	depth: boolean;
	depthThickness: float32;
}

export function defaults(this typeof CollisionModule): CollisionModule {
	return {
		enabled: false, collisionType: CollisionType.Planes, mode: CollisionMode.Collision3D,
		planes: [], dampen: zero(), bounce: one(), lifetimeLoss: zero(), minKillSpeed: 0.0,
		maxKillSpeed: 10000.0, radiusScale: 1.0, collidesWith: 0xFFFFFFFF,
		sendCollisionMessages: false, sdf: SdfCollision.None, depth: false, depthThickness: -1.0,
	};
}

export enum TriggerAction {
	Ignore,
	Kill,
	Callback,
}

export struct TriggerModule {
	enabled: boolean;
	inside: TriggerAction;
	outside: TriggerAction;
	enter: TriggerAction;
	exit: TriggerAction;
	radiusScale: float32;
	colliders: Vec<ParticleCollider>;
}

export function defaults(this typeof TriggerModule): TriggerModule {
	return {
		enabled: false, inside: TriggerAction.Kill, outside: TriggerAction.Ignore,
		enter: TriggerAction.Ignore, exit: TriggerAction.Ignore, radiusScale: 1.0, colliders: [],
	};
}
