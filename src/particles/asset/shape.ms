import { Vec3, vec3 } from "../../math/math3d";
import { MinMaxCurve } from "../curve";
import { one } from "./values";

// ParticleSystemShapeType (PSE:130-179) without the obsolete shell values; the sprite and renderer
// sources are listed so an import names them, and the simulation refuses them.
export enum ShapeType {
	Sphere,
	Hemisphere,
	Cone,
	ConeVolume,
	Box,
	BoxShell,
	BoxEdge,
	Circle,
	SingleSidedEdge,
	Donut,
	Rectangle,
	Mesh,
	MeshRenderer,
	SkinnedMeshRenderer,
	Sprite,
	SpriteRenderer,
	// Godot's EMISSION_SHAPE_SPHERE (particle_process_material.cpp:645-651): a point on the sphere
	// times a linear fraction of the radius, so particles crowd the centre.
	GodotSphere,
	// VFX Graph's Set Position (SDF): the system's distanceField, on its surface at radiusThickness
	// 0 and through all of it at 1. Placed as the field is, not by the emitter.
	DistanceField,
	// VFX Graph's Set Position (Depth): what the system's sceneDepth shows, but for the far plane.
	// The GPU target only.
	SceneDepth,
}

// ParticleSystemMeshShapeType (PSE): what of the mesh given to placeSpawnMesh a spawn stands on.
export enum MeshShapeType {
	Vertex,
	Edge,
	Triangle,
}

export enum ShapeMultiModeValue {
	Random,
	Loop,
	PingPong,
	BurstSpread,
}

export enum ConeEmitFrom {
	Base,
	Volume,
}

export struct ShapeModule {
	enabled: boolean;
	shapeType: ShapeType;
	radius: float32;
	radiusThickness: float32;
	radiusMode: ShapeMultiModeValue;
	radiusSpread: float32;
	radiusSpeed: MinMaxCurve;
	angle: float32;
	length: float32;
	boxThickness: Vec3;
	arc: float32;
	arcMode: ShapeMultiModeValue;
	arcSpread: float32;
	arcSpeed: MinMaxCurve;
	donutRadius: float32;
	meshShapeType: MeshShapeType;
	// How far along its normal a mesh's spawn stands from it.
	normalOffset: float32;
	position: Vec3;
	rotation: Vec3;
	scale: Vec3;
	alignToDirection: boolean;
	randomDirectionAmount: float32;
	sphericalDirectionAmount: float32;
	randomPositionAmount: float32;
}

export function defaults(this typeof ShapeModule): ShapeModule {
	return {
		enabled: true, shapeType: ShapeType.Cone, radius: 1.0, radiusThickness: 1.0,
		radiusMode: ShapeMultiModeValue.Random, radiusSpread: 0.0, radiusSpeed: one(),
		angle: 25.0, length: 5.0, boxThickness: vec3(0.0, 0.0, 0.0), arc: 360.0,
		arcMode: ShapeMultiModeValue.Random, arcSpread: 0.0, arcSpeed: one(),
		donutRadius: 0.2, meshShapeType: MeshShapeType.Vertex, normalOffset: 0.0,
		position: vec3(0.0, 0.0, 0.0), rotation: vec3(0.0, 0.0, 0.0),
		scale: vec3(1.0, 1.0, 1.0), alignToDirection: false, randomDirectionAmount: 0.0,
		sphericalDirectionAmount: 0.0, randomPositionAmount: 0.0,
	};
}

// Godot ParticleProcessMaterial's direction, spread and flatness (get_random_direction_from_spread,
// particle_process_material.cpp:775-807 at f62fdbde): the start velocity points within `spread`
// degrees of `direction`, flattened toward its xz plane by `flatness`, whatever the shape's
// position; space2D turns it in the xy plane alone.
export struct SpreadModule {
	enabled: boolean;
	direction: Vec3;
	spread: float32;
	flatness: float32;
}

export function defaults(this typeof SpreadModule): SpreadModule {
	return { enabled: false, direction: vec3(1.0, 0.0, 0.0), spread: 45.0, flatness: 0.0 };
}
