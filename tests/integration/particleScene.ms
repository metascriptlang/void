// One small scene of particles drawn twice through the same app code, its systems on the CPU target and
// then on the GPU target, and the two pictures held to each other: puffs blended in sorted order, sparks
// with trails, and tumbling boxes of two meshes. Then a system that knows the floor only from the depth
// the renderer drew, whose particles have to stay on it. VOID_PARTICLE_SCENE_CONTROL=1 leaves the sort
// out of the GPU's puffs, 2 the depth out of the last system; each has to fail.

import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Mat4, Vec3, Vec4, identity, translation, vec3 } from "../../src/math/math3d";
import { FilterMode, Wrap } from "../../src/gpu/state";
import { doorReadBuffer } from "../../src/gpu/doorGpu";
import {
	BILLBOARD_UNIFORM_LENGTH, BILLBOARD_UNIFORM_SLOT, LIGHT_UNIFORM_LENGTH, MATERIAL_UNIFORM_SLOT, Program,
	UNLIT_MATERIAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH, VertexLayout,
} from "../../src/void3d/gpu3d";
import { Material, MaterialKind } from "../../src/void3d/material";
import { MeshData, Rgba, addTexturedQuad } from "../../src/void3d/meshData";
import {
	DrawContext, DrawItem, MaterialId, MeshId, addMaterial, addMeshData, addTexture, reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import {
	GradientKind, constantColor, constantCurve, curveOf, key, rgbaColor, twoConstants,
} from "../../src/particles/curve";
import {
	ParticleSortMode, ParticleSystemAsset, RenderMode, ShapeType, SimTarget, SimulationSpace,
} from "../../src/particles/asset";
import { PARTICLE_COLUMNS, POS_Y } from "../../src/particles/columns";
import { COUNTERS, aliveCounter, aliveList, columnsBuffer, countersBuffer } from "../../src/particles/gpuExecutor";
import { ParticleSystem, closeGpuTarget, gpuTargetOf, playSystem, updateSystem } from "../../src/particles/system";
import {
	ParticleWriter3D, TrailStream, addParticleStream,
	addTrailStream, writeParticleStream, writeTrailStream,
} from "../../src/void3d/particleWriter";
import { ParticleMeshes, addParticleMeshes, writeParticleMeshes } from "../../src/void3d/particleMeshWriter";
import { Camera3D, CameraView, ProjectionKind } from "../../src/void3d/camera";
import { ForwardRenderer, renderFrame } from "../../src/void3d/forwardRenderer";
import { bitcastU32toF32 } from "../../src/shader/std";
import {
	voidCaptureBackend, voidCaptureEnvInt, voidCaptureExit, voidCaptureGrab, voidCapturePixel, voidCaptureWritePng,
} from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const STEP: float64 = 1.0 / 60.0;
const FRAMES: int32 = 45;
const FALL_FRAMES: int32 = 100;
const CAPACITY: int32 = 1024;
const FLOOR: float32 = -0.5;
const CONTROL: int32 = voidCaptureEnvInt("VOID_PARTICLE_SCENE_CONTROL", 0);

let context: DrawContext = DrawContext.withUniformCapacity(2048);
let forward: ForwardRenderer | null = null;
let systems: Vec<ParticleSystem> = [];
let puffs: MeshId = { store: 0, index: -1, generation: 0 };
let trails: Vec<TrailStream> = [];
let boxes: ParticleMeshes = { meshes: [], streams: [] };
let boxMeshes: Vec<MeshId> = [];
let floorMesh: MeshId = { store: 0, index: -1, generation: 0 };
let blended: MaterialId | null = null;
let solid: MaterialId | null = null;
let writer: ParticleWriter3D = ParticleWriter3D.create();
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
// 0 the scene on the CPU target, 1 on the GPU's, 2 the fall onto the floor.
let phase: int32 = 0;
let frameCount: int32 = 0;
let onCpu: Vec<int64> = [];
const PLACES: Vec<Vec3> = [vec3(-1.9, 0.0, 0.0), vec3(0.0, -0.4, 0.0), vec3(1.9, 0.0, 0.0)];
const EYE: Vec3 = vec3(0.0, 0.0, 4.0);
const FORWARD: Vec3 = vec3(0.0, 0.0, -1.0);
const UP: Vec3 = vec3(0.0, 1.0, 0.0);

function fail(message: string): void {
	console.log(`FAIL particle scene: phase ${phase} frame ${frameCount}: ${message}`);
	voidCaptureExit(1);
}

function emitter(target: SimTarget, rate: float32): ParticleSystemAsset {
	let a = ParticleSystemAsset.defaults();
	a.simTarget = target;
	a.main.maxParticles = CAPACITY;
	a.main.startLifetime = twoConstants(0.4, 0.7);
	a.main.simulationSpace = SimulationSpace.World;
	a.main.gravityModifier = constantCurve(0.0);
	a.emission.rateOverTime = constantCurve(rate);
	a.shape.shapeType = ShapeType.Sphere;
	a.shape.radius = 0.4;
	return a;
}

function puffsOf(target: SimTarget): ParticleSystemAsset {
	let a = emitter(target, 700.0);
	a.main.startSpeed = constantCurve(0.3);
	a.main.startSizeX = twoConstants(0.2, 0.4);
	a.main.startRotationZ = twoConstants(0.0, 3.0);
	a.main.startColor = {
		...constantColor(rgbaColor(1.0, 0.1, 0.0, 0.7)), mode: GradientKind.TwoColors,
		minColor: rgbaColor(0.0, 0.2, 1.0, 0.7), maxColor: rgbaColor(1.0, 0.3, 0.0, 0.7),
	};
	a.sizeOverLifetime.enabled = true;
	a.sizeOverLifetime.x = curveOf(1.0, { keys: [key(0.0, 0.3), key(1.0, 1.0)] });
	a.noise.enabled = true;
	a.renderer.sortMode = CONTROL == 1 && target == SimTarget.Gpu ? ParticleSortMode.None : ParticleSortMode.Distance;
	return a;
}

function sparksOf(target: SimTarget): ParticleSystemAsset {
	let a = emitter(target, 120.0);
	a.main.startSpeed = twoConstants(1.0, 2.0);
	a.main.startSizeX = constantCurve(0.08);
	a.main.startColor = constantColor(rgbaColor(1.0, 0.9, 0.3, 1.0));
	a.main.gravityModifier = constantCurve(0.2);
	a.trails.enabled = true;
	a.trails.lifetime = constantCurve(0.4);
	a.trails.minVertexDistance = 0.02;
	return a;
}

function boxesOf(target: SimTarget): ParticleSystemAsset {
	let a = emitter(target, 100.0);
	a.main.startSpeed = constantCurve(0.8);
	a.main.startSizeX = constantCurve(0.15);
	a.main.startRotation3D = true;
	a.main.startRotationX = twoConstants(0.0, 3.0);
	a.main.startRotationY = twoConstants(0.0, 3.0);
	a.main.startRotationZ = twoConstants(0.0, 3.0);
	a.rotationOverLifetime.enabled = true;
	a.rotationOverLifetime.z = constantCurve(2.0);
	a.renderer.renderMode = RenderMode.Mesh;
	a.renderer.meshCount = 2;
	a.renderer.meshWeights = [1.0, 1.0, 0.0, 0.0];
	return a;
}

function fallingOf(): ParticleSystemAsset {
	let a = emitter(SimTarget.Gpu, 200.0);
	a.main.startLifetime = constantCurve(5.0);
	a.main.startSpeed = constantCurve(0.2);
	a.main.startSizeX = constantCurve(0.05);
	a.main.gravityModifier = constantCurve(0.5);
	a.collision.enabled = true;
	a.collision.bounce = constantCurve(0.2);
	a.collision.dampen = constantCurve(0.3);
	a.collision.depth = CONTROL != 2;
	return a;
}

function played(asset: ParticleSystemAsset, at: Vec3): ParticleSystem {
	const made = ParticleSystem.create(asset, 5);
	if (!made.ok) { fail(`create refused: ${made.error}`); unreachable; }
	let sys = made.value;
	sys.clock.fixedStep = STEP;
	playSystem(sys, translation(at.x, at.y, at.z));
	return sys;
}

function open(target: SimTarget): void {
	systems = [played(puffsOf(target), PLACES[0]), played(sparksOf(target), PLACES[1]), played(boxesOf(target), PLACES[2])];
	const puffStream = addParticleStream(context, systems[0], VertexLayout.ParticleVisual);
	const trailStream = addTrailStream(context, systems[1]);
	const boxStreams = addParticleMeshes(context, systems[2], boxMeshes);
	if (!puffStream.ok || !trailStream.ok || !boxStreams.ok) { fail("a stream was refused"); unreachable; }
	puffs = puffStream.value;
	trails = [trailStream.value];
	boxes = boxStreams.value;
}

// A box about the origin whose faces fade from `color`, so a wrong turn shows.
function boxMesh(color: Rgba, size: Vec3): MeshId {
	let data: MeshData = MeshData.withUvs();
	const axes: Vec<Vec3> = [vec3(1.0, 0.0, 0.0), vec3(0.0, 1.0, 0.0), vec3(0.0, 0.0, 1.0)];
	const half = vec3(size.x * 0.5, size.y * 0.5, size.z * 0.5);
	for (let face = 0; face < 6; face++) {
		const n = axes[face / 2].scaled(face % 2 == 0 ? 1.0 : -1.0);
		const u = axes[(face / 2 + 1) % 3];
		const v = n.cross(u);
		const at = (x: float32, y: float32): Vec3 => {
			const p = n + u.scaled(x) + v.scaled(y);
			return vec3(p.x * half.x, p.y * half.y, p.z * half.z);
		};
		const shade: float32 = 1.0 - (face as float32) * 0.12;
		const built = addTexturedQuad(data, at(-1.0, -1.0), at(1.0, -1.0), at(1.0, 1.0), at(-1.0, 1.0), n, {
			red: color.red * shade, green: color.green * shade, blue: color.blue * shade, alpha: 1.0,
		});
		if (!built.ok) { fail(`a face was refused: ${built.error.toString()}`); }
	}
	const added = addMeshData(context, data);
	if (!added.ok) { fail(`a box was refused: ${added.error.toString()}`); unreachable; }
	return added.value;
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	gfxSetup();
	const made = ForwardRenderer.create(context, GREY);
	if (!made.ok) { fail("forward preset refused"); unreachable; }
	forward = made.value;
	const white = addTexture(context, { pixels: [0xFFFFFFFF], width: 1, height: 1, filter: FilterMode.Nearest, wrap: Wrap.Clamp });
	const looks = reserveUniforms(context, BILLBOARD_UNIFORM_SLOT, BILLBOARD_UNIFORM_LENGTH);
	const block = reserveUniforms(context, MATERIAL_UNIFORM_SLOT, UNLIT_MATERIAL_UNIFORM_LENGTH);
	if (!white.ok || !looks.ok || !block.ok) { fail("a texture or block was refused"); unreachable; }
	const wroteLooks = writeUniforms(context, looks.value, [1, 1, 1, 1, 0, 0, 0, 0] as Vec<float32>);
	const wroteBlock = writeUniforms(context, block.value, [0, 0, 0, 0, 1, 1, 1, 1] as Vec<float32>);
	if (!wroteLooks.ok || !wroteBlock.ok) { fail("a uniform write was refused"); }
	const a = addMaterial(context, {
		...Material.ofKind(Program.ParticleVisual, MaterialKind.Alpha), texture: white.value, uniforms: looks.value,
	});
	const b = addMaterial(context, {
		...Material.ofKind(Program.UnlitTextured, MaterialKind.Opaque), texture: white.value, uniforms: block.value,
	});
	if (!a.ok || !b.ok) { fail("a material was refused"); unreachable; }
	blended = a.value;
	solid = b.value;
	boxMeshes = [
		boxMesh({ red: 0.1, green: 1.0, blue: 0.2, alpha: 1.0 }, vec3(1.0, 1.0, 1.0)),
		boxMesh({ red: 1.0, green: 0.2, blue: 0.9, alpha: 1.0 }, vec3(0.6, 1.4, 0.6)),
	];
	floorMesh = boxMesh({ red: 0.5, green: 0.5, blue: 0.5, alpha: 1.0 }, vec3(8.0, 0.2, 8.0));
	open(SimTarget.Cpu);
}

function draw(items: Vec<DrawItem>, view: CameraView): void {
	view.writeCameraBlock(cameraValues);
	const fwd: ForwardRenderer | null = forward;
	if (fwd === null) { unreachable; }
	let drawn = items;
	const done = renderFrame(fwd, drawn, cameraValues, lights, WIDTH, HEIGHT);
	if (!done.ok) { fail(`forward refused: ${done.error.toString()}`); }
}

function sceneFrame(material: MaterialId, opaque: MaterialId): void {
	for (let i = 0; i < 3; i++) {
		let sys = systems[i];
		const at = PLACES[i];
		if (!updateSystem(sys, STEP, translation(at.x, at.y, at.z)).ok) { fail("update refused"); }
		systems[i] = sys;
	}
	const puffed = writeParticleStream(context, puffs, writer, systems[0], EYE, FORWARD);
	if (!puffed.ok) { fail(`puffs refused: ${puffed.error}`); }
	let trail: TrailStream = trails[0];
	const trailed = writeTrailStream(context, trail, systems[1], vec3(1.0, 0.0, 0.0), UP);
	if (!trailed.ok) { fail(`trails refused: ${trailed.error}`); }
	trails[0] = trail;
	const runs = writeParticleMeshes(context, boxes, writer, systems[2], EYE, FORWARD, UP);
	if (!runs.ok) { fail(`boxes refused: ${runs.error}`); unreachable; }
	let items: Vec<DrawItem> = [
		{ mesh: puffs, material, world: identity() }, { mesh: trail.mesh, material, world: identity() },
	];
	for (let m = 0; m < 2; m++) {
		items.push({ mesh: boxMeshes[m], material: opaque, world: identity(), instances: runs.value[m] });
	}
	const camera: Camera3D = {
		position: EYE, yaw: 0.0, pitch: 0.0, nearPlane: 0.1, farPlane: 10.0,
		projection: { kind: ProjectionKind.Orthographic, worldPerTexel: 0.02, snap: false },
	};
	const view = camera.resolve(WIDTH, HEIGHT);
	if (!view.ok) { fail("the camera was refused"); unreachable; }
	draw(items, view.value);
}

function pixels(): Vec<int64> {
	if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
	let out: Vec<int64> = [];
	for (let y = 0; y < HEIGHT; y++) {
		for (let x = 0; x < WIDTH; x++) { out.push(voidCapturePixel(0, x, y)); }
	}
	return out;
}

// The pixels of each third of the picture that show particles, and those the two targets draw apart.
function compare(onGpu: Vec<int64>): void {
	const names: string[] = ["puffs", "sparks", "boxes"];
	const grey: int64 = onCpu[0];
	for (let part = 0; part < 3; part++) {
		let shown: int32 = 0;
		let apart: int32 = 0;
		for (let y = 0; y < HEIGHT; y++) {
			for (let x = part * WIDTH / 3; x < (part + 1) * WIDTH / 3; x++) {
				const a: int64 = onCpu[y * WIDTH + x];
				const b: int64 = onGpu[y * WIDTH + x];
				if (a != grey || b != grey) { shown++; }
				let off = false;
				for (let shift: int64 = 8; shift <= 24; shift += 8) {
					const d = ((a >> shift) & 255) - ((b >> shift) & 255);
					off = off || d > 12 || d < -12;
				}
				if (off) { apart++; }
			}
		}
		console.log(`particle scene: ${names[part]}: ${shown} pixels shown, ${apart} apart`);
		if (shown < 1500) { fail(`the ${names[part]} are hardly drawn`); }
		if (apart * 100 > shown) { fail(`the ${names[part]} differ between the targets`); }
	}
}

function words(buffer: uint32, count: int32): Vec<uint32> {
	let bytes: Vec<uint8> = new Array(count * 4);
	if (doorReadBuffer(buffer, bytes) != 1) { fail("a buffer readback failed"); }
	let out: Vec<uint32> = [];
	for (let i = 0; i < count; i++) {
		out.push((bytes[i * 4] as uint32) | ((bytes[i * 4 + 1] as uint32) << 8) |
			((bytes[i * 4 + 2] as uint32) << 16) | ((bytes[i * 4 + 3] as uint32) << 24));
	}
	return out;
}

function fallFrame(material: MaterialId, opaque: MaterialId): void {
	const fwd: ForwardRenderer | null = forward;
	if (fwd === null) { unreachable; }
	let sys = systems[0];
	sys.sceneDepth = fwd.depthSeen();
	if (!updateSystem(sys, STEP, translation(0.0, 0.6, 0.0)).ok) { fail("update refused"); }
	systems[0] = sys;
	const camera: Camera3D = {
		position: vec3(0.0, 2.5, 4.0), yaw: 0.0, pitch: 0.6, nearPlane: 0.1, farPlane: 20.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 1.0 },
	};
	const view = camera.resolve(WIDTH, HEIGHT);
	if (!view.ok) { fail("the camera was refused"); unreachable; }
	const drawn = writeParticleStream(context, puffs, writer, sys, camera.position, view.value.basis.forward);
	if (!drawn.ok) { fail(`the falling stream was refused: ${drawn.error}`); }
	draw([
		{ mesh: floorMesh, material: opaque, world: translation(0.0, FLOOR - 0.1, 0.0) },
		{ mesh: puffs, material, world: identity() },
	], view.value);
}

function landed(): void {
	const sim = gpuTargetOf(systems[0]);
	const count = words(sim.countersBuffer(), COUNTERS)[sim.aliveCounter()] as int32;
	const list = words(sim.aliveList(), sim.capacity);
	const columns = words(sim.columnsBuffer(), sim.stride * PARTICLE_COLUMNS);
	let lowest: float32 = 100.0;
	let resting: int32 = 0;
	for (let k = 0; k < count; k++) {
		const y = bitcastU32toF32(columns[POS_Y * sim.stride + (list[k] as int32)]);
		lowest = Math.min(lowest, y);
		if (y < FLOOR + 0.2) { resting++; }
	}
	console.log(`particle scene: ${count} falling, ${resting} near the floor at ${FLOOR}, the lowest at ${lowest}`);
	if (count < 200 || resting < 50) { fail("too few particles reached the floor"); }
	if (lowest < FLOOR - 0.08) { fail("a particle fell through the floor the depth buffer shows"); }
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("framebuffer size changed"); }
	const material: MaterialId | null = blended;
	const opaque: MaterialId | null = solid;
	if (material === null || opaque === null) { unreachable; }
	if (phase < 2) { sceneFrame(material, opaque); } else { fallFrame(material, opaque); }
	frameCount = frameCount + 1;
	if (frameCount < (phase < 2 ? FRAMES : FALL_FRAMES)) { return; }
	if (phase == 0) {
		onCpu = pixels();
		const _saved = voidCaptureWritePng(0, "particleSceneCpu.png");
		open(SimTarget.Gpu);
	} else if (phase == 1) {
		const onGpu = pixels();
		const _saved = voidCaptureWritePng(0, "particleSceneGpu.png");
		compare(onGpu);
		for (let i = 0; i < 3; i++) {
			let sys = systems[i];
			closeGpuTarget(sys);
			systems[i] = sys;
		}
		systems = [played(fallingOf(), vec3(0.0, 0.6, 0.0))];
		const stream = addParticleStream(context, systems[0], VertexLayout.ParticleVisual);
		if (!stream.ok) { fail("the falling stream was refused"); unreachable; }
		puffs = stream.value;
	} else {
		landed();
		console.log("PASS particle scene: both targets draw one picture, and the depth buffer holds what falls on it");
		voidCaptureExit(0);
	}
	phase = phase + 1;
	frameCount = 0;
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
