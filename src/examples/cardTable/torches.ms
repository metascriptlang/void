// The two torches: a pole, an emissive bowl, a point light that flickers and a particle flame.

import { Mat4, vec3 } from "../../math/math3d";
import { RenderState } from "../../gpu/state";
import {
	Program,
	ProgramKey,
	EMISSIVE_COLOR,
	EMISSIVE_STRENGTH,
	EMISSIVE_LENGTH,
	emissiveBase,
} from "../../void3d/gpu3d";
import { Material, Phase, MaterialKind, ShadowCasting } from "../../void3d/material";
import { TextureId } from "../../void3d/texture";
import { MeshId, MaterialId, StreamError, addStreamMesh, writeStream } from "../../void3d/draw";
import {
	Transform3D,
	NodeId3D,
	SceneError,
	LightKind,
	LightInstance,
	NO_NODE_ID,
	addLightNode,
	setLightPower,
} from "../../void3d/scene";
import {
	EmitterState,
	ShapeKind,
	ValueKind,
	constant,
	fromHeaps,
	HEAPS_GRAVITY,
	HeapsLoweringError,
} from "../../void3d/fromHeaps";
import {
	ParticleSystem, ParticleSystemError, playSystem, updateSystem,
} from "../../particles/system";
import { ParticleSystemAsset } from "../../particles/asset";
import {
	ParticleWriter3D, ParticleWriteError, writeParticlePoints, PARTICLE_INSTANCE_STRIDE,
} from "../../void3d/particleWriter";
import { cube, texelOf } from "./placeholders";
import { block, context, litBlock, material, place, scene, solid, stop } from "./table";

export const TORCH_X: float32 = 3.2;
export const TORCH_Z: float32 = -1.8;
export const FLAME_BASE: float32 = 1.05;

const PARTICLE_STEP: float64 = 1.0 / 60.0;
const PARTICLE_WARMUP: int32 = 90;
const FLICKER_FRAMES: int32 = 6;

let torchLights: Vec<NodeId3D> = [];
let torchA: ParticleSystem = systemOf(11);
let torchB: ParticleSystem = systemOf(23);
let particleWriter: ParticleWriter3D = ParticleWriter3D.create();
let torchANode: NodeId3D = NO_NODE_ID;
let torchBNode: NodeId3D = NO_NODE_ID;
let torchAMesh: MeshId = { store: 0, index: 0, generation: 0 };
let torchBMesh: MeshId = { store: 0, index: 0, generation: 0 };
let torchAInstances: Vec<float32> = new Array(flameState().maxParts * PARTICLE_INSTANCE_STRIDE);
let torchBInstances: Vec<float32> = new Array(flameState().maxParts * PARTICLE_INSTANCE_STRIDE);

function flameState(): EmitterState {
	const base: EmitterState = EmitterState.defaults();
	return {
		...base,
		emitRate: constant(42.0),
		maxParts: 64,
		shape: { kind: ShapeKind.Sphere, radius: constant(0.08) },
		life: constant(1.0),
		size: constant(0.15),
		speed: constant(0.0),
		gravity: constant(-2.4),
		turbulence: {
			...base.turbulence,
			enabled: true,
			noiseStrength: 0.5,
			noiseScale: 1.0,
			influence: { kind: ValueKind.Linear, start: -0.0322, length: 0.1322 },
		},
		colors: [
			{ time: 0.0, color: 0xFFE070 },
			{ time: 0.5, color: 0xFF7A20 },
			{ time: 1.0, color: 0x9A2A10 },
		],
		alpha: { kind: ValueKind.Linear, start: 1.5, length: -1.2 },
	};
}

function systemOf(seed: uint32): ParticleSystem {
	const asset: Result<ParticleSystemAsset, HeapsLoweringError> = fromHeaps(flameState());
	if (!asset.ok) { unreachable; }
	const made: Result<ParticleSystem, ParticleSystemError> = ParticleSystem.create(asset.value, seed);
	if (!made.ok) { unreachable; }
	let sys: ParticleSystem = made.value;
	sys.gravity = HEAPS_GRAVITY;
	return sys;
}

function torch(x: float32, which: int32): NodeId3D {
	const wood: TextureId = solid(texelOf(70, 46, 28));
	const pole: Material = Material.ofKind(Program.LitTextured, MaterialKind.Opaque);
	const poleMaterial: MaterialId = material({ ...pole, texture: wood, uniforms: litBlock() });
	const poleAt: Transform3D = Transform3D.fromTranslation(vec3(x, 0.45, TORCH_Z));
	const _pole: NodeId3D = place(scene.rootId(), poleAt, cube(0.14, 0.9, 0.14), poleMaterial);

	const key: ProgramKey = ProgramKey.of(Program.LitTextured).withEmissive();
	let bowlValues: Vec<float32> = [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];
	for (let i = 0; i < EMISSIVE_LENGTH; i++) { bowlValues.push(1.0); }
	const emitted: int32 = emissiveBase(key);
	bowlValues[emitted + EMISSIVE_COLOR] = 1.0;
	bowlValues[emitted + EMISSIVE_COLOR + 1] = 0.5;
	bowlValues[emitted + EMISSIVE_COLOR + 2] = 0.1;
	bowlValues[emitted + EMISSIVE_STRENGTH] = 1.5;
	const bowl: Material = Material.keyed(key, RenderState.defaults(), Phase.Opaque)
		.withShadows(ShadowCasting.Off, true);
	const bowlMaterial: MaterialId = material({
		...bowl, texture: wood, emissiveTexture: solid(0xFFFFFFFF), uniforms: block(bowlValues),
	});
	const bowlAt: Transform3D = Transform3D.fromTranslation(vec3(x, 0.96, TORCH_Z));
	const _bowl: NodeId3D = place(scene.rootId(), bowlAt, cube(0.32, 0.12, 0.32), bowlMaterial);

	const flame: LightInstance = {
		kind: LightKind.Point, color: vec3(1.0, 0.55, 0.2), radius: 3.6, power: 1.2, priority: 0,
	};
	const lightAt: Transform3D = Transform3D.fromTranslation(vec3(x, 1.3, TORCH_Z));
	torchLights.push(addLightNode(scene, scene.rootId(), lightAt, flame));

	const stream: Result<MeshId, StreamError> =
		addStreamMesh(context, flameState().maxParts);
	if (!stream.ok) { stop("a flame stream was refused"); unreachable; }
	const particles: MaterialId =
		material(Material.ofKind(Program.Particle, MaterialKind.AlphaKill));
	const emitterAt: Transform3D = Transform3D.fromTranslation(vec3(x, FLAME_BASE, TORCH_Z));
	const emitter: NodeId3D = place(scene.rootId(), emitterAt, stream.value, particles);
	if (which == 0) { torchAMesh = stream.value; } else { torchBMesh = stream.value; }
	return emitter;
}

function advance(ref emitter: ParticleSystem, node: NodeId3D): boolean {
	const world: Result<Mat4, SceneError> = scene.worldOf(node);
	if (!world.ok) { return false; }
	return updateSystem(emitter, PARTICLE_STEP, world.value).ok;
}

function draw(
	ref emitter: ParticleSystem,
	stream: MeshId,
	instances: Span<float32>,
): boolean {
	const written: Result<int32, ParticleWriteError> = writeParticlePoints(
		particleWriter, emitter, vec3(0.0, 0.0, 0.0), vec3(0.0, 0.0, 1.0), instances);
	if (!written.ok) { return false; }
	return writeStream(context, stream, instances, written.value).ok;
}

// Plants both torches, each side of the board.
export function plantTorches(): void {
	torchANode = torch(-TORCH_X, 0);
	torchBNode = torch(TORCH_X, 1);
}

// Starts both flames where their nodes stand now, already burning.
export function lightTorches(): void {
	const worldA: Result<Mat4, SceneError> = scene.worldOf(torchANode);
	const worldB: Result<Mat4, SceneError> = scene.worldOf(torchBNode);
	if (!worldA.ok || !worldB.ok) { stop("a flame emitter has no world"); unreachable; }
	playSystem(torchA, worldA.value);
	playSystem(torchB, worldB.value);
	for (let i = 0; i < PARTICLE_WARMUP; i++) {
		if (!advance(torchA, torchANode) || !advance(torchB, torchBNode)) {
			stop("a flame emitter refused a warm-up step");
			unreachable;
		}
	}
}

// The torches' light steps at ten frames a second, as a campfire's does.
export function flicker(frame: int32): void {
	const step: int32 = frame / FLICKER_FRAMES;
	setLightPower(scene, torchLights[0], 1.0 + 0.1 * (((step * 7) % 5) as float32));
	setLightPower(scene, torchLights[1], 1.0 + 0.1 * (((step * 3 + 2) % 5) as float32));
}

export function stepTorches(): boolean {
	return advance(torchA, torchANode) && advance(torchB, torchBNode) &&
		draw(torchA, torchAMesh, torchAInstances) &&
		draw(torchB, torchBMesh, torchBInstances);
}
