import { Vec3, vec3 } from "../../math/math3d";
import { Texture3d } from "../../shader/std";
import { MinMaxCurve } from "../curve";
import { one } from "./values";

export enum ForceFieldShape {
	Sphere,
	Hemisphere,
	Cylinder,
	Box,
}

// ParticleSystemForceField: a scene object the app places; ExternalForces filters and scales the
// fields that act on this system. Shipped as Godot's attractor plus the Unity names that map 1:1.
export struct ForceField {
	shape: ForceFieldShape;
	position: Vec3;
	startRange: float32;
	endRange: float32;
	length: float32;
	direction: Vec3;
	gravity: float32;
	gravityFocus: float32;
	drag: float32;
	multiplyDragByParticleSize: boolean;
	multiplyDragByParticleVelocity: boolean;
	layer: int32;
}

export struct ExternalForcesModule {
	enabled: boolean;
	multiplier: MinMaxCurve;
	influenceMask: uint32;
}

export function defaults(this typeof ExternalForcesModule): ExternalForcesModule {
	return { enabled: false, multiplier: one(), influenceMask: 0xFFFFFFFF };
}

// A 3D texture the app places in the simulation space: the box it fills, scaled, turned in the
// Shape module's order and moved. The vector field's texels hold a vector in xyz; the distance
// field's x holds the distance to the surface over the box's longest side, negative inside.
export struct ParticleVolume {
	texture: Texture3d;
	position: Vec3;
	rotation: Vec3;
	scale: Vec3;
}

// The volume of a system whose app placed none.
export function noVolume(): ParticleVolume {
	const unit: Vec3 = vec3(1.0, 1.0, 1.0);
	return {
		texture: { width: 0, height: 0, depth: 0, texels: [] }, position: vec3(0.0, 0.0, 0.0),
		rotation: vec3(0.0, 0.0, 0.0), scale: unit,
	};
}

// VFX Graph's Vector Field Force over ParticleSystem.vectorField. A relative force draws the
// velocity to the field's value at `drag` a second, an absolute one adds it.
export struct VectorFieldModule {
	enabled: boolean;
	intensity: float32;
	relative: boolean;
	drag: float32;
	// Texels from 0 to 1 that stand for -1 to 1.
	unsignedNormalized: boolean;
	// Nothing is felt outside the box; otherwise the texture repeats.
	closed: boolean;
	conserveMagnitude: boolean;
}

export function defaults(this typeof VectorFieldModule): VectorFieldModule {
	return {
		enabled: false, intensity: 1.0, relative: true, drag: 1.0, unsignedNormalized: true,
		closed: false, conserveMagnitude: false,
	};
}

// VFX Graph's Conform to Sphere, in the simulation space.
export struct ConformToSphereModule {
	enabled: boolean;
	center: Vec3;
	radius: float32;
	attractionSpeed: float32;
	attractionForce: float32;
	stickDistance: float32;
	stickForce: float32;
}

export function defaults(this typeof ConformToSphereModule): ConformToSphereModule {
	return {
		enabled: false, center: vec3(0.0, 0.0, 0.0), radius: 1.0, attractionSpeed: 5.0,
		attractionForce: 20.0, stickDistance: 0.1, stickForce: 50.0,
	};
}

// VFX Graph's Conform to Signed Distance Field, over ParticleSystem.distanceField.
export struct ConformToSdfModule {
	enabled: boolean;
	attractionSpeed: float32;
	attractionForce: float32;
	stickDistance: float32;
	stickForce: float32;
}

export function defaults(this typeof ConformToSdfModule): ConformToSdfModule {
	return {
		enabled: false, attractionSpeed: 5.0, attractionForce: 20.0, stickDistance: 0.1,
		stickForce: 50.0,
	};
}
