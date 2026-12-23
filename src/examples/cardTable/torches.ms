// The two torches: a pole, an emissive bowl, a point light that flickers and a particle flame.

import { vec3 } from "../../math/math3d";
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
import { MeshId, addStreamMesh, writeStream } from "../../void3d/draw";
import {
	Transform3D, NodeId3D, LightKind, LightInstance, addLightNode, setLightPower,
} from "../../void3d/scene";
import {
	EmitterState, ShapeKind, ValueKind, constant, fromHeaps, HEAPS_GRAVITY,
} from "../../void3d/fromHeaps";
import { ParticleSystem, playSystem, updateSystem } from "../../particles/system";
import {
	ParticleWriter3D, writeParticlePoints, PARTICLE_INSTANCE_STRIDE,
} from "../../void3d/particleWriter";
import { cube, texelOf } from "./placeholders";
import { block, context, litBlock, made, material, place, scene, solid, stop } from "./table";

export const TORCH_X: float32 = 3.2;
export const TORCH_Z: float32 = -1.8;
export const FLAME_BASE: float32 = 1.05;

const PARTICLE_STEP: float64 = 1.0 / 60.0;
const PARTICLE_WARMUP: int32 = 90;
const FLICKER_FRAMES: int32 = 6;

struct Flicker {
	stride: int32;
	offset: int32;
}

struct Torch {
	flame: ParticleSystem;
	emitter: NodeId3D;
	light: NodeId3D;
	flicker: Flicker;
	stream: MeshId;
	instances: Vec<float32>;
}

let torches: Vec<Torch> = [];
let particleWriter = ParticleWriter3D.create();

function flameState(): EmitterState {
	const base = EmitterState.defaults();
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

function flameSystem(state: EmitterState, seed: uint32): ParticleSystem {
	const asset = made(fromHeaps(state), "a flame's emitter");
	let system = made(ParticleSystem.create(asset, seed), "a flame");
	system.gravity = HEAPS_GRAVITY;
	return system;
}

function plantPole(x: float32, wood: TextureId): void {
	const base = Material.ofKind(Program.LitTextured, MaterialKind.Opaque);
	const pole = material({ ...base, texture: wood, uniforms: litBlock() });
	const at = Transform3D.fromTranslation(vec3(x, 0.45, TORCH_Z));
	const _pole = place(at, cube(0.14, 0.9, 0.14), pole);
}

function plantBowl(x: float32, wood: TextureId): void {
	const key = ProgramKey.of(Program.LitTextured).withEmissive();
	let values: Vec<float32> = [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];
	for (let i = 0; i < EMISSIVE_LENGTH; i++) { values.push(1.0); }
	const emitted = emissiveBase(key);
	values[emitted + EMISSIVE_COLOR] = 1.0;
	values[emitted + EMISSIVE_COLOR + 1] = 0.5;
	values[emitted + EMISSIVE_COLOR + 2] = 0.1;
	values[emitted + EMISSIVE_STRENGTH] = 1.5;
	const base = Material.keyed(key, RenderState.defaults(), Phase.Opaque)
		.withShadows(ShadowCasting.Off, true);
	const bowl = material({
		...base, texture: wood, emissiveTexture: solid(0xFFFFFFFF), uniforms: block(values),
	});
	const at = Transform3D.fromTranslation(vec3(x, 0.96, TORCH_Z));
	const _bowl = place(at, cube(0.32, 0.12, 0.32), bowl);
}

function plantLight(x: float32): NodeId3D {
	const flame: LightInstance = {
		kind: LightKind.Point, color: vec3(1.0, 0.55, 0.2), radius: 3.6, power: 1.2, priority: 0,
	};
	const at = Transform3D.fromTranslation(vec3(x, 1.3, TORCH_Z));
	return addLightNode(scene, scene.rootId(), at, flame);
}

function plantTorch(x: float32, seed: uint32, flicker: Flicker): Torch {
	const wood = solid(texelOf(70, 46, 28));
	plantPole(x, wood);
	plantBowl(x, wood);
	const light = plantLight(x);
	const state = flameState();
	const stream = made(addStreamMesh(context, state.maxParts), "a flame stream");
	const particles = material(Material.ofKind(Program.Particle, MaterialKind.AlphaKill));
	const at = Transform3D.fromTranslation(vec3(x, FLAME_BASE, TORCH_Z));
	return {
		flame: flameSystem(state, seed),
		emitter: place(at, stream, particles),
		light,
		flicker,
		stream,
		instances: new Array(state.maxParts * PARTICLE_INSTANCE_STRIDE),
	};
}

export function plantTorches(): void {
	torches.push(plantTorch(-TORCH_X, 11, { stride: 7, offset: 0 }));
	torches.push(plantTorch(TORCH_X, 23, { stride: 3, offset: 2 }));
}

function play(this ref torch: Torch): void {
	playSystem(torch.flame, made(scene.worldOf(torch.emitter), "a flame's world"));
}

function advance(this ref torch: Torch): boolean {
	const world = scene.worldOf(torch.emitter);
	return world.ok && updateSystem(torch.flame, PARTICLE_STEP, world.value).ok;
}

function draw(this ref torch: Torch): boolean {
	const written = writeParticlePoints(
		particleWriter, torch.flame, vec3(0.0, 0.0, 0.0), vec3(0.0, 0.0, 1.0), torch.instances,
	);
	return written.ok && writeStream(context, torch.stream, torch.instances, written.value).ok;
}

// The flames already burn in the first frame.
export function lightTorches(): void {
	for (let i = 0; i < torches.length; i++) {
		torches[i].play();
		for (let step = 0; step < PARTICLE_WARMUP; step++) {
			if (!torches[i].advance()) { stop("a flame emitter refused a warm-up step"); }
		}
	}
}

// The torches' light steps at ten frames a second, as a campfire's does.
export function flicker(frame: int32): void {
	const step = frame / FLICKER_FRAMES;
	for (let i = 0; i < torches.length; i++) {
		const own = torches[i].flicker;
		const power = 1.0 + 0.1 * (((step * own.stride + own.offset) % 5) as float32);
		setLightPower(scene, torches[i].light, power);
	}
}

export function stepTorches(): boolean {
	for (let i = 0; i < torches.length; i++) {
		if (!torches[i].advance() || !torches[i].draw()) { return false; }
	}
	return true;
}
