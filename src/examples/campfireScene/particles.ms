import { Program, ProgramKey } from "../../void3d/gpu3d";
import { Material, Phase } from "../../void3d/material";
import { MeshId, MaterialId, NO_MESH, addMaterial } from "../../void3d/draw";
import { vec3 } from "../../math/math3d";
import { NodeId3D, Transform3D, addMeshNode, syncWorld, NO_NODE_ID } from "../../void3d/scene";
import {
	EmitterState,
	ShapeKind,
	ValueKind,
	Converge,
	constant,
	fromHeaps,
	HEAPS_GRAVITY,
} from "../../void3d/fromHeaps";
import { ParticleSystem, playSystem, updateSystem } from "../../particles/system";
import {
	ParticleWriter3D,
	addParticleStream,
	writeParticleStream,
} from "../../void3d/particleWriter";
import { context, tree } from "./stage";
import { UNCULLED } from "./materials";

const PARTICLE_STEP: float64 = 1.0 / 30.0;
const PARTICLE_WARMUP_STEPS: int32 = 240;
const SNOW_SEED: uint32 = 12345;
const EMBER_SEED: uint32 = 777;
const SNOW_HEIGHT: float32 = 6.0;
const EMBER_HEIGHT: float32 = 0.35;

enum ParticleSetupError {
	MaterialRefused,
	StreamRefused,
	NodeRefused,
	EmitterRefused,
}

interface Emitter {
	system: ParticleSystem;
	height: float32;
	node: NodeId3D;
	stream: MeshId;
}

let particlesWanted: boolean = false;

const snow: Emitter = emitterOf(snowState(), SNOW_SEED, SNOW_HEIGHT);
const embers: Emitter = emitterOf(emberState(), EMBER_SEED, EMBER_HEIGHT);

let particleWriter: ParticleWriter3D = ParticleWriter3D.create();

// Snow and embers on the particle path. Off by default, so the configurations that predate them
// still draw what they drew.
export function configureCampfireParticles(on: boolean): void {
	particlesWanted = on;
}

function snowState(): EmitterState {
	return {
		...EmitterState.defaults(),
		emitRate: constant(45.0),
		maxParts: 400,
		shape: { kind: ShapeKind.Disc, radius: constant(13.0) },
		life: constant(7.0),
		size: constant(0.07),
		speed: constant(0.0),
		gravity: { kind: ValueKind.Random, start: 0.15, length: 0.15, converge: Converge.No },
		force: { x: constant(0.08), y: constant(0.0), z: constant(0.0) },
		colors: [{ time: 0.0, color: 0xE6ECFF }],
		alpha: { kind: ValueKind.Linear, start: 1.4, length: -1.0 },
	};
}

function emberState(): EmitterState {
	return {
		...EmitterState.defaults(),
		emitRate: constant(10.0),
		maxParts: 48,
		shape: { kind: ShapeKind.Cone, radius: constant(0.12), angle: constant(0.5) },
		life: { kind: ValueKind.Random, start: 1.0, length: 1.0, converge: Converge.No },
		size: constant(0.08),
		speed: { kind: ValueKind.Random, start: 0.5, length: 0.5, converge: Converge.No },
		gravity: constant(-0.4),
		force: { x: constant(0.1), y: constant(0.0), z: constant(0.0) },
		colors: [
			{ time: 0.0, color: 0xFFE070 },
			{ time: 0.4, color: 0xFF7A20 },
			{ time: 1.0, color: 0x9A2A10 },
		],
		alpha: { kind: ValueKind.Linear, start: 1.5, length: -1.2 },
	};
}

function emitterOf(state: EmitterState, seed: uint32, height: float32): Emitter {
	const asset = fromHeaps(state);
	if (!asset.ok) { unreachable; }
	const made = ParticleSystem.create(asset.value, seed);
	if (!made.ok) { unreachable; }
	let system: ParticleSystem = made.value;
	system.gravity = HEAPS_GRAVITY;
	return { system: system, height: height, node: NO_NODE_ID, stream: NO_MESH };
}

function addStream(this emitter: Emitter): Result<void, ParticleSetupError> {
	const added = addParticleStream(context, emitter.system);
	if (!added.ok) { return Result.err(ParticleSetupError.StreamRefused); }
	emitter.stream = added.value;
	return Result.ok(null);
}

function place(
	this emitter: Emitter,
	root: NodeId3D,
	material: MaterialId,
): Result<void, ParticleSetupError> {
	const at = Transform3D.fromTranslation(vec3(0.0, emitter.height, 0.0));
	const placed = addMeshNode(tree, root, at, emitter.stream, material);
	if (!placed.ok) { return Result.err(ParticleSetupError.NodeRefused); }
	emitter.node = placed.value;
	return Result.ok(null);
}

function play(this emitter: Emitter): Result<void, ParticleSetupError> {
	const world = tree.worldOf(emitter.node);
	if (!world.ok) { return Result.err(ParticleSetupError.NodeRefused); }
	playSystem(emitter.system, world.value);
	return Result.ok(null);
}

function advance(this emitter: Emitter): boolean {
	const world = tree.worldOf(emitter.node);
	return world.ok && updateSystem(emitter.system, PARTICLE_STEP, world.value).ok;
}

function draw(this emitter: Emitter): boolean {
	return writeParticleStream(
		context, emitter.stream, particleWriter, emitter.system,
		vec3(0.0, 0.0, 0.0), vec3(0.0, 0.0, 1.0),
	).ok;
}

export function setupParticles(root: NodeId3D): Result<void, ParticleSetupError> {
	if (!particlesWanted) { return Result.ok(null); }
	const key = ProgramKey.of(Program.Particle).withCutout();
	const material = addMaterial(context, Material.keyed(key, UNCULLED, Phase.Opaque));
	if (!material.ok) { return Result.err(ParticleSetupError.MaterialRefused); }
	try snow.addStream();
	try embers.addStream();
	try snow.place(root, material.value);
	try embers.place(root, material.value);
	const _synced = syncWorld(tree);
	try snow.play();
	try embers.play();
	for (let step = 0; step < PARTICLE_WARMUP_STEPS; step++) {
		if (!snow.advance() || !embers.advance()) {
			return Result.err(ParticleSetupError.EmitterRefused);
		}
	}
	return Result.ok(null);
}

export function stepParticles(): boolean {
	if (!particlesWanted) { return true; }
	return snow.advance() && embers.advance() && snow.draw() && embers.draw();
}
