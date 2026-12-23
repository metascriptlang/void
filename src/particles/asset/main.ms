import { Transform, Vec3, vec3 } from "../../math/math3d";
import { constantColor, constantCurve, MinMaxCurve, MinMaxGradient, WHITE } from "../curve";
import { one, Range, unitRange, zero } from "./values";

export enum SimulationSpace {
	Local,
	World,
}

export enum GravitySource {
	Physics3D,
	Physics2D,
}

export enum ScalingMode {
	Hierarchy,
	Local,
	Shape,
}

export enum EmitterVelocityMode {
	Transform,
	Custom,
}

export enum StopAction {
	None,
	Disable,
	Destroy,
	Callback,
}

export enum CullingMode {
	Automatic,
	PauseAndCatchup,
	Pause,
	AlwaysSimulate,
}

export enum RingBufferMode {
	Disabled,
	PauseUntilReplaced,
	LoopUntilReplaced,
}

export struct MainModule {
	duration: float32;
	loop: boolean;
	prewarm: boolean;
	startDelay: MinMaxCurve;
	startLifetime: MinMaxCurve;
	startSpeed: MinMaxCurve;
	startSize3D: boolean;
	startSizeX: MinMaxCurve;
	startSizeY: MinMaxCurve;
	startSizeZ: MinMaxCurve;
	startRotation3D: boolean;
	startRotationX: MinMaxCurve;
	startRotationY: MinMaxCurve;
	startRotationZ: MinMaxCurve;
	flipRotation: float32;
	startColor: MinMaxGradient;
	gravitySource: GravitySource;
	gravityModifier: MinMaxCurve;
	simulationSpace: SimulationSpace;
	simulationSpeed: float32;
	scalingMode: ScalingMode;
	playOnAwake: boolean;
	emitterVelocityMode: EmitterVelocityMode;
	emitterVelocity: Vec3;
	maxParticles: int32;
	stopAction: StopAction;
	cullingMode: CullingMode;
	ringBufferMode: RingBufferMode;
	ringBufferLoopRange: Range;
	useAutoRandomSeed: boolean;
	randomSeed: uint32;
}

export function defaults(this typeof MainModule): MainModule {
	return {
		duration: 5.0, loop: true, prewarm: false, startDelay: zero(),
		startLifetime: constantCurve(5.0), startSpeed: constantCurve(5.0),
		startSize3D: false, startSizeX: one(), startSizeY: one(), startSizeZ: one(),
		startRotation3D: false, startRotationX: zero(), startRotationY: zero(),
		startRotationZ: zero(), flipRotation: 0.0, startColor: constantColor(WHITE),
		gravitySource: GravitySource.Physics3D, gravityModifier: zero(),
		simulationSpace: SimulationSpace.Local, simulationSpeed: 1.0,
		scalingMode: ScalingMode.Local, playOnAwake: true,
		emitterVelocityMode: EmitterVelocityMode.Transform, emitterVelocity: vec3(0.0, 0.0, 0.0),
		maxParticles: 1000, stopAction: StopAction.None, cullingMode: CullingMode.Automatic,
		ringBufferMode: RingBufferMode.Disabled, ringBufferLoopRange: unitRange(),
		useAutoRandomSeed: true, randomSeed: 0,
	};
}
