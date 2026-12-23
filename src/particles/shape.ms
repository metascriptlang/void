// Unity's Shape module (docs/PARTICLES-SIM.md §2) for T0: its checks, its rows for the block both
// targets sample (shapeBlock.ms), and Godot's spread.

import { Vec3, vec3, Mat4, identity, scaling, rotationX, rotationY, rotationZ, translation } from "../math/math3d";
import { ShapeModule, ShapeType, ShapeMultiModeValue, SpreadModule } from "./asset";
import { unitDraw } from "./curve";
import { vec4f } from "../shader/std";
import {
	MODE_BURST_SPREAD, MODE_LOOP, MODE_PING_PONG, MODE_RANDOM, SHAPE_BOX, SHAPE_BOX_EDGE, SHAPE_BOX_SHELL,
	SHAPE_CIRCLE, SHAPE_CONE, SHAPE_CONE_VOLUME, SHAPE_DONUT, SHAPE_EDGE, SHAPE_FIELD, SHAPE_GODOT_SPHERE, SHAPE_HEMISPHERE,
	SHAPE_MESH, SHAPE_POINT, SHAPE_RECTANGLE, SHAPE_SEEN, SHAPE_SPHERE, ShapeRows, ShapeSpot, shapeSpot,
} from "./shapeBlock";
import { AxisRows, axisRows } from "./spawnRun";

export struct ShapeSample {
	position: Vec3;
	direction: Vec3;
}

// Where a spawn sits among the particles of its step or burst, for BurstSpread, and the emitter's
// Loop/PingPong timers at the spawn instant.
export struct ShapeSlot {
	index: int32;
	count: int32;
	arcTimer: float32;
	radiusTimer: float32;
}

export enum ShapeError {
	// A sprite or a renderer: give its mesh to placeSpawnMesh under ShapeType.Mesh.
	RendererSource,
	NegativeRadius,
	ThicknessOutOfRange,
}

const DEGREE: float32 = 0.017453292519943295;

const DRAW_SPREAD_A: uint32 = 114;
const DRAW_SPREAD_B: uint32 = 115;
// Godot's own constant in get_random_direction_from_spread.
const GODOT_PI: float32 = 3.14159;

// Refuses what the simulation cannot sample.
export function validate(this shape: ShapeModule): Result<int32, ShapeError> {
	if (!shape.enabled) { return Result.ok(0); }
	const renderer: boolean = match (shape.shapeType) {
		ShapeType.MeshRenderer | ShapeType.SkinnedMeshRenderer | ShapeType.Sprite | ShapeType.SpriteRenderer => true,
		_ => false,
	};
	if (renderer) { return Result.err(ShapeError.RendererSource); }
	if (shape.radius < 0.0 || shape.donutRadius < 0.0) { return Result.err(ShapeError.NegativeRadius); }
	if (shape.radiusThickness < 0.0 || shape.radiusThickness > 1.0) {
		return Result.err(ShapeError.ThicknessOutOfRange);
	}
	return Result.ok(1);
}

// Scale, then Unity's Z-X-Y Euler rotation in degrees, then translation.
export function placed(position: Vec3, rotation: Vec3, scale: Vec3): Mat4 {
	return scaling(scale.x, scale.y, scale.z) * rotationZ(rotation.z * DEGREE)
		* rotationX(rotation.x * DEGREE) * rotationY(rotation.y * DEGREE)
		* translation(position.x, position.y, position.z);
}

export function shapeMatrix(this shape: ShapeModule): Mat4 {
	return placed(shape.position, shape.rotation, shape.scale);
}

function shapeKind(shape: ShapeModule): float32 {
	if (!shape.enabled) { return SHAPE_POINT; }
	return match (shape.shapeType) {
		ShapeType.Sphere => SHAPE_SPHERE,
		ShapeType.Hemisphere => SHAPE_HEMISPHERE,
		ShapeType.Cone => SHAPE_CONE,
		ShapeType.ConeVolume => SHAPE_CONE_VOLUME,
		ShapeType.Box => SHAPE_BOX,
		ShapeType.BoxShell => SHAPE_BOX_SHELL,
		ShapeType.BoxEdge => SHAPE_BOX_EDGE,
		ShapeType.Circle => SHAPE_CIRCLE,
		ShapeType.SingleSidedEdge => SHAPE_EDGE,
		ShapeType.Donut => SHAPE_DONUT,
		ShapeType.Rectangle => SHAPE_RECTANGLE,
		ShapeType.GodotSphere => SHAPE_GODOT_SPHERE,
		ShapeType.Mesh => SHAPE_MESH,
		ShapeType.DistanceField => SHAPE_FIELD,
		ShapeType.SceneDepth => SHAPE_SEEN,
		ShapeType.MeshRenderer | ShapeType.SkinnedMeshRenderer | ShapeType.Sprite | ShapeType.SpriteRenderer => SHAPE_POINT,
	};
}

function modeKind(mode: ShapeMultiModeValue): float32 {
	return match (mode) {
		ShapeMultiModeValue.Random => MODE_RANDOM,
		ShapeMultiModeValue.Loop => MODE_LOOP,
		ShapeMultiModeValue.PingPong => MODE_PING_PONG,
		ShapeMultiModeValue.BurstSpread => MODE_BURST_SPREAD,
	};
}

// Whether a spawn stands on what the app placed (surfaceBlock.ms), and whether that lies in the
// simulation's space, where the emitter does not move it.
export function onPlaced(shape: Borrow<ShapeModule>): boolean { return shape.enabled && shapeKind(shape) >= SHAPE_MESH; }
export function inSimulation(shape: ShapeRows): boolean { return shape.kind.x >= SHAPE_FIELD; }

// The rows shapeSpot reads, `patches` the patches of a mesh. A disabled module emits from the origin
// along +Z, its transform unused.
export function shapeRows(shape: ShapeModule, patches: int32 = 0): ShapeRows {
	const kind: float32 = shapeKind(shape);
	const m: Mat4 = shape.enabled && kind < SHAPE_FIELD ? shape.shapeMatrix() : identity();
	const to: AxisRows = axisRows(m);
	const mesh: boolean = kind == SHAPE_MESH;
	return {
		kind: vec4f(
			kind, mesh ? shape.normalOffset : shape.radius, shape.radiusThickness, mesh ? patches as float32 : shape.donutRadius,
		),
		cone: vec4f(
			Math.tan((shape.angle * DEGREE) as float64) as float32, shape.length, shape.arc,
			(shape.arc >= 360.0 ? 1.0 : 0.0) as float32,
		),
		modes: vec4f(modeKind(shape.arcMode), shape.arcSpread, modeKind(shape.radiusMode), shape.radiusSpread),
		blend: shape.enabled ?
			vec4f(shape.sphericalDirectionAmount, shape.randomDirectionAmount, shape.randomPositionAmount, 0.0) :
			vec4f(0.0, 0.0, 0.0, 0.0),
		toX: to.x, toY: to.y, toZ: to.z,
	};
}

export function sampleShape(shape: ShapeRows, seed: uint32, slot: ShapeSlot): ShapeSample {
	return sampleOf(shapeSpot(
		shape, seed, vec4f(slot.index as float32, slot.count as float32, slot.arcTimer, slot.radiusTimer),
	));
}

export function sampleOf(spot: ShapeSpot): ShapeSample {
	return {
		position: vec3(spot.position.x, spot.position.y, spot.position.z),
		direction: vec3(spot.direction.x, spot.direction.y, spot.direction.z),
	};
}

// get_random_direction_from_spread (cpp:775-807), with Godot's rand_from_seed_m1_p1 as a draw in -1..1.
export function spreadDirection(spread: SpreadModule, seed: uint32, space2D: boolean): Vec3 {
	const spreadRad: float32 = spread.spread * (GODOT_PI / 180.0);
	const d: Vec3 = spread.direction;
	let angle1: float32 = (unitDraw(seed, DRAW_SPREAD_A) * 2.0 - 1.0) * spreadRad;
	if (space2D) {
		angle1 = angle1 + (d.x != 0.0 ? Math.atan2(d.y as float64, d.x as float64) as float32
			: Math.sign(d.y as float64) as float32 * (GODOT_PI / 2.0));
		return vec3(Math.cos(angle1 as float64) as float32, Math.sin(angle1 as float64) as float32, 0.0);
	}
	const angle2: float32 = (unitDraw(seed, DRAW_SPREAD_B) * 2.0 - 1.0) * spreadRad * (1.0 - spread.flatness);
	const xzX: float32 = Math.sin(angle1 as float64) as float32;
	const xzZ: float32 = Math.cos(angle1 as float64) as float32;
	const yzY: float32 = Math.sin(angle2 as float64) as float32;
	let yzZ: float32 = Math.cos(angle2 as float64) as float32;
	yzZ = yzZ / Math.max(0.0001, Math.sqrt(Math.abs(yzZ) as float64) as float32);
	const local: Vec3 = vec3(xzX * yzZ, yzY, xzZ * yzZ);
	const axis: Vec3 = d.length() > 0.0 ? d.normalized() : vec3(0.0, 0.0, 1.0);
	let binormal: Vec3 = vec3(0.0, 1.0, 0.0).cross(axis);
	if (binormal.length() < 0.0001) { binormal = vec3(0.0, 0.0, 1.0); }
	binormal = binormal.normalized();
	const normal: Vec3 = binormal.cross(axis);
	return (binormal.scaled(local.x) + normal.scaled(local.y) + axis.scaled(local.z)).normalized();
}
