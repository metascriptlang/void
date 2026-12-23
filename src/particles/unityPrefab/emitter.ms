import {
	CullingMode, EmissionModule, EmitterVelocityMode, GravitySource, MainModule, MeshShapeType,
	RingBufferMode, ScalingMode, ShapeModule, ShapeMultiModeValue, ShapeType, SimulationSpace,
	StopAction,
} from "../asset";
import { PrefabError } from "./error";
import { Place } from "./place";
import { curve, gradient } from "./curves";

export function spaceOf(world: boolean): SimulationSpace {
	return world ? SimulationSpace.World : SimulationSpace.Local;
}

export function readMain(
	ps: Place, hasRigidbody: boolean, ref main: MainModule,
): Result<void, PrefabError> {
	main.duration = try ps.number("lengthInSec");
	main.loop = try ps.flag("looping");
	main.prewarm = try ps.flag("prewarm");
	main.playOnAwake = try ps.flag("playOnAwake");
	main.startDelay = try ps.curve("startDelay");
	main.simulationSpeed = try ps.number("simulationSpeed");
	main.stopAction = (try ps.oneOf("stopAction", 4)) as StopAction;
	main.cullingMode = (try ps.oneOf("cullingMode", 4)) as CullingMode;
	main.ringBufferMode = (try ps.oneOf("ringBufferMode", 3)) as RingBufferMode;
	main.ringBufferLoopRange = try ps.range("ringBufferLoopRange");
	main.useAutoRandomSeed = try ps.flag("autoRandomSeed");
	main.randomSeed = try ps.natural("randomSeed");
	main.scalingMode = (try ps.oneOf("scalingMode", 3)) as ScalingMode;
	if (try ps.flag("useUnscaledTime")) {
		return Result.err(ps.unsupported("useUnscaledTime", "the asset has no unscaled time"));
	}
	// moveWithTransform holds ParticleSystemSimulationSpace: 0 Local, 1 World, 2 Custom.
	const space: int32 = try ps.oneOf("moveWithTransform", 3);
	if (space == 2) {
		return Result.err(ps.unsupported("moveWithTransform", "custom simulation space"));
	}
	main.simulationSpace = spaceOf(space == 1);
	const velocityMode: int32 = try ps.oneOf("emitterVelocityMode", 3);
	if (velocityMode == 1 && hasRigidbody) {
		return Result.err(ps.unsupported("emitterVelocityMode", "Rigidbody emitter velocity"));
	}
	main.emitterVelocityMode = velocityMode == 2
		? EmitterVelocityMode.Custom
		: EmitterVelocityMode.Transform;
	return readInitial(try ps.field("InitialModule"), main);
}

function readInitial(m: Place, ref main: MainModule): Result<void, PrefabError> {
	main.startLifetime = try m.curve("startLifetime");
	main.startSpeed = try m.curve("startSpeed");
	main.startSize3D = try m.flag("size3D");
	main.startSizeX = try m.curve("startSize");
	main.startSizeY = try m.curve("startSizeY");
	main.startSizeZ = try m.curve("startSizeZ");
	main.startRotation3D = try m.flag("rotation3D");
	main.startRotationX = try m.curve("startRotationX");
	main.startRotationY = try m.curve("startRotationY");
	main.startRotationZ = try m.curve("startRotation");
	main.flipRotation = try m.number("randomizeRotationDirection");
	main.startColor = try m.gradient("startColor");
	main.gravitySource = (try m.oneOf("gravitySource", 2)) as GravitySource;
	main.gravityModifier = try m.curve("gravityModifier");
	main.maxParticles = try m.integer("maxNumParticles");
	main.emitterVelocity = try m.vector("customEmitterVelocity");
	return Result.ok(null);
}

export function readEmission(m: Place, ref emission: EmissionModule): Result<void, PrefabError> {
	emission.enabled = try m.flag("enabled");
	emission.rateOverTime = try m.curve("rateOverTime");
	emission.rateOverDistance = try m.curve("rateOverDistance");
	emission.bursts = [];
	for (const item of try m.items("m_Bursts")) {
		emission.bursts.push({
			time: try item.number("time"),
			count: try item.curve("countCurve"),
			cycleCount: try item.integer("cycleCount"),
			repeatInterval: try item.number("repeatInterval"),
			probability: try item.number("probability"),
		});
	}
	return Result.ok(null);
}

// Unity's shape numbering; the shell variants (1, 3, 7, 9, 11) are the base shape at thickness 0.
function shapeTypeOf(v: int32): ShapeType {
	return match (v) {
		0 | 1 => ShapeType.Sphere,
		2 | 3 => ShapeType.Hemisphere,
		4 | 7 => ShapeType.Cone,
		5 => ShapeType.Box,
		6 => ShapeType.Mesh,
		8 | 9 => ShapeType.ConeVolume,
		10 | 11 => ShapeType.Circle,
		12 => ShapeType.SingleSidedEdge,
		13 => ShapeType.MeshRenderer,
		14 => ShapeType.SkinnedMeshRenderer,
		15 => ShapeType.BoxShell,
		16 => ShapeType.BoxEdge,
		17 => ShapeType.Donut,
		18 => ShapeType.Rectangle,
		19 => ShapeType.Sprite,
		_ => ShapeType.SpriteRenderer,
	};
}

function isShell(v: int32): boolean {
	return match (v) {
		1 | 3 | 7 | 9 | 11 => true,
		_ => false,
	};
}

export function readShape(m: Place, ref shape: ShapeModule): Result<void, PrefabError> {
	shape.enabled = try m.flag("enabled");
	const unityType: int32 = try m.oneOf("type", 21);
	shape.shapeType = shapeTypeOf(unityType);
	const thickness: float32 = try m.number("radiusThickness");
	shape.radiusThickness = isShell(unityType) ? 0.0 : thickness;
	shape.angle = try m.number("angle");
	shape.length = try m.number("length");
	shape.boxThickness = try m.vector("boxThickness");
	shape.donutRadius = try m.number("donutRadius");
	shape.meshShapeType = (try m.oneOf("placementMode", 3)) as MeshShapeType;
	shape.normalOffset = try m.number("m_MeshNormalOffset");
	shape.position = try m.vector("m_Position");
	shape.rotation = try m.vector("m_Rotation");
	shape.scale = try m.vector("m_Scale");
	shape.alignToDirection = try m.flag("alignToDirection");
	shape.randomDirectionAmount = try m.number("randomDirectionAmount");
	shape.sphericalDirectionAmount = try m.number("sphericalDirectionAmount");
	shape.randomPositionAmount = try m.number("randomPositionAmount");
	if ((try m.reference("m_Texture")) != "0") {
		return Result.err(m.unsupported("m_Texture", "shape texture tint and clip"));
	}
	const radius: Place = try m.field("radius");
	shape.radius = try radius.number("value");
	shape.radiusMode = (try radius.oneOf("mode", 4)) as ShapeMultiModeValue;
	shape.radiusSpread = try radius.number("spread");
	shape.radiusSpeed = try radius.curve("speed");
	const arc: Place = try m.field("arc");
	shape.arc = try arc.number("value");
	shape.arcMode = (try arc.oneOf("mode", 4)) as ShapeMultiModeValue;
	shape.arcSpread = try arc.number("spread");
	shape.arcSpeed = try arc.curve("speed");
	return Result.ok(null);
}
