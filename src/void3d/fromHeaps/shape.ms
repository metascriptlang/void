import { Vec3, vec3 } from "../../math/math3d";
import { ParticleSystemAsset, ShapeModule, ShapeType } from "../../particles/asset";
import { HeapsLoweringError, constantOf } from "./loweringError";
import { EmitterState, ParticleValue, ShapeKind } from "./state";

const HALF_PI: float64 = 1.5707963267948966;
const DEGREES: float64 = 57.29577951308232;
const MIN_RING_RADIUS: float32 = 0.001;

function shapeConstant(v: ParticleValue): Result<float32, HeapsLoweringError> {
	const c: float32 = try constantOf(v, HeapsLoweringError.ShapeValueNotConstant);
	if (c < 0.0) { return Result.err(HeapsLoweringError.NegativeShapeValue); }
	return Result.ok(c);
}

// Local +Z is the emission axis of every Unity shape; this turns it into the port's +Y.
const EMIT_UP: Vec3 = { x: -90.0, y: 0.0, z: 0.0 };

function pointShape(shape: ShapeModule, y: float32): ShapeModule {
	return {
		...shape, shapeType: ShapeType.Cone, radius: 0.0, angle: 0.0, position: vec3(0.0, y, 0.0),
	};
}

// A Unity Circle lies in local XY, so the port's ring axis picks the turn that puts it
// perpendicular to the axis.
function ringRotation(axis: Vec3): Result<Vec3, HeapsLoweringError> {
	const x: boolean = axis.x != 0.0;
	const y: boolean = axis.y != 0.0;
	const z: boolean = axis.z != 0.0;
	const count: int32 = (x ? 1 : 0) + (y ? 1 : 0) + (z ? 1 : 0);
	if (count == 0 || (count == 1 && z)) { return Result.ok(vec3(0.0, 0.0, 0.0)); }
	if (count == 1 && y) { return Result.ok(EMIT_UP); }
	if (count == 1 && x) { return Result.ok(vec3(0.0, 90.0, 0.0)); }
	return Result.err(HeapsLoweringError.RingAxisNotAligned);
}

export function lowerShape(
	ref a: ParticleSystemAsset, state: EmitterState,
): Result<void, HeapsLoweringError> {
	const shell: boolean = state.emitFromShell;
	let shape: ShapeModule = {
		...a.shape, rotation: EMIT_UP, radiusThickness: shell ? 0.0 : 1.0,
		randomDirectionAmount: state.randomDir ? 1.0 : 0.0,
	};
	match (state.shape.kind) {
		ShapeKind.Line => {
			const size: float32 = try shapeConstant(state.shape.size);
			if (shell || size == 0.0) {
				shape = pointShape(shape, size);
			} else {
				shape = {
					...shape, shapeType: ShapeType.Box, scale: vec3(0.0, 0.0, size),
					position: vec3(0.0, size * 0.5, 0.0),
				};
			}
		},
		ShapeKind.Sphere => {
			const radius: float32 = try shapeConstant(state.shape.radius);
			shape = { ...shape, shapeType: ShapeType.Sphere, radius: radius };
		},
		ShapeKind.Cone => {
			const angle: float32 =
				try constantOf(state.shape.angle, HeapsLoweringError.ShapeValueNotConstant);
			if (!(angle >= 0.0 && (angle as float64) < HALF_PI)) {
				return Result.err(HeapsLoweringError.ConeAngleOutOfRange);
			}
			shape = {
				...pointShape(shape, 0.0), angle: ((angle as float64) * DEGREES) as float32,
			};
		},
		ShapeKind.Disc => {
			const radius: float32 = try shapeConstant(state.shape.radius);
			shape = { ...shape, shapeType: ShapeType.Circle, radius: radius };
		},
		ShapeKind.Point => { shape = pointShape(shape, 0.0); },
		ShapeKind.Box => {
			const ex: float32 =
				try constantOf(state.shape.extents.x, HeapsLoweringError.ShapeValueNotConstant);
			const ey: float32 =
				try constantOf(state.shape.extents.y, HeapsLoweringError.ShapeValueNotConstant);
			const ez: float32 =
				try constantOf(state.shape.extents.z, HeapsLoweringError.ShapeValueNotConstant);
			const width: float32 = ex < 0.0 ? -2.0 * ex : 2.0 * ex;
			const height: float32 = ey < 0.0 ? -2.0 * ey : 2.0 * ey;
			const depth: float32 = ez < 0.0 ? -2.0 * ez : 2.0 * ez;
			if (height == 0.0) {
				shape = {
					...shape,
					shapeType: ShapeType.Rectangle,
					scale: vec3(width, depth, 1.0),
				};
			} else {
				shape = {
					...shape, shapeType: shell ? ShapeType.BoxShell : ShapeType.Box,
					scale: vec3(width, depth, height),
				};
			}
		},
		ShapeKind.Ring => {
			const outer: float32 = try shapeConstant(state.shape.radius);
			const inner: float32 = try shapeConstant(state.shape.inner);
			if (state.shape.height != 0.0) { return Result.err(HeapsLoweringError.RingNotFlat); }
			const turn: Vec3 = try ringRotation(state.shape.axis);
			const reach: float32 = outer > MIN_RING_RADIUS ? outer : MIN_RING_RADIUS;
			if (inner > reach) { return Result.err(HeapsLoweringError.RingInnerAboveOuter); }
			shape = {
				...shape, shapeType: ShapeType.Circle, radius: reach,
				radiusThickness: 1.0 - inner / reach,
				rotation: turn,
			};
		},
	};
	a.shape = shape;
	return Result.ok(null);
}
