// One small scene of particles drawn twice through the same app code, its systems on the CPU target and
// then on the GPU target, and the two pictures held to each other: puffs blended in sorted order, sparks
// with trails, and tumbling boxes of two meshes. Then a system that knows the floor only from the depth
// the renderer drew, whose particles have to stay on it. Last UnderRealm's torch, drawn on each target and
// held to tests/fixtures/particles/torch.png, which VOID_PARTICLE_SCENE_RECORD=1 writes from the CPU's.
// A browser has no file and reads no buffer back at once: there the fall is left out and the torch is held
// between the targets, and WebGL2, which has no sort, trails or meshes on the GPU, draws the torch alone.
// VOID_PARTICLE_SCENE_CONTROL=1 leaves the sort out of the GPU's puffs, 2 the depth out of the falling
// system, 3 the noise out of the GPU's torch; each has to fail.

import "../../src/test/everyRow";
import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Mat4, Vec3, Vec4, identity, translation, vec3 } from "../../src/math/math3d";
import { FilterMode, Wrap } from "../../src/gpu/state";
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
	GradientKind, ParticleColor, constantColor, constantCurve, curveOf, gradientOf, key, rgbaColor, solidGradient,
	twoConstants,
} from "../../src/particles/curve";
import { shaderNoiseScale } from "../../src/particles/noise";
import {
	ParticleSortMode, ParticleSystemAsset, RenderMode, ShapeType, SimTarget, SimulationSpace,
} from "../../src/particles/asset";
import { ParticleSystem, closeGpuTarget, playSystem, updateSystem } from "../../src/particles/system";
import {
	ParticleWriter3D, TrailStream, addParticleStream,
	addTrailStream, writeParticleStream, writeTrailStream,
} from "../../src/void3d/particleWriter";
import { ParticleMeshes, addParticleMeshes, writeParticleMeshes } from "../../src/void3d/particleMeshWriter";
import { Camera3D, CameraView, ProjectionKind } from "../../src/void3d/camera";
import { ForwardRenderer, renderFrame } from "../../src/void3d/forwardRenderer";
import {
	voidCaptureBackend, voidCaptureEnvInt, voidCaptureExit, voidCaptureGrab, voidCapturePixel, voidCaptureWritePng,
} from "../capture/capture.h";
import { depthAsAsked } from "../harness/reverseDepth";
import { voidRunConfigured } from "../harness/window";
import { BufferId } from "../../src/gpu/handles";

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const STEP: float64 = 1.0 / 60.0;
const FRAMES: int32 = 45;
const FALL_FRAMES: int32 = 100;
const CAPACITY: int32 = 1024;
const FLOOR: float32 = -0.5;
const TORCH_FRAMES: int32 = 150;
const TORCH_PICTURE: string = "tests/fixtures/particles/torch.png";
const CONTROL: int32 = voidCaptureEnvInt("VOID_PARTICLE_SCENE_CONTROL", 0);
// UnderRealm's torch holds as many particles as it can, and full, WebGL2 gives a birth the oldest one's slot
// where the other targets drop it: there it gets room to spare.
when (webgl2) {
	const TORCH_ALONE: boolean = true;
	const ROOM: int32 = 8;
} else {
	const TORCH_ALONE: boolean = false;
	const ROOM: int32 = 0;
}
const RECORD: boolean = voidCaptureEnvInt("VOID_PARTICLE_SCENE_RECORD", 0) == 1;

let context: DrawContext = DrawContext.withUniformCapacity(2048);
let forward: ForwardRenderer | null = null;
let systems: Vec<ParticleSystem> = [];
let puffs: MeshId = { store: 0, index: -1, generation: 0 };
let trails: Vec<TrailStream> = [];
let boxes: ParticleMeshes = { meshes: [], streams: [] };
let boxMeshes: Vec<MeshId> = [];
let floorMesh: MeshId = { store: 0, index: -1, generation: 0 };
let blended: MaterialId | null = null;
let burning: MaterialId | null = null;
let torchStreams: Vec<MeshId> = [];
let solid: MaterialId | null = null;
let writer: ParticleWriter3D = ParticleWriter3D.create();
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
// 0 the scene on the CPU target, 1 on the GPU's, 2 the fall onto the floor, 3 the torch on the CPU
// target, 4 on the GPU's.
let phase: int32 = 0;
let frameCount: int32 = 0;
let onCpu: Vec<int64> = [];
const PLACES: Vec<Vec3> = [vec3(-1.9, 0.0, 0.0), vec3(0.0, -0.4, 0.0), vec3(1.9, 0.0, 0.0)];
const EYE: Vec3 = vec3(0.0, 0.0, 4.0);
const FORWARD: Vec3 = vec3(0.0, 0.0, -1.0);
const UP: Vec3 = vec3(0.0, 1.0, 0.0);
const FOOT: Vec3 = vec3(0.0, -1.0, 0.0);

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

// The flame, smoke and sparks of UnderRealm's torch (its src/table/torches.ms, Godot's fire_light.tscn).
function torchOf(target: SimTarget): Vec<ParticleSystemAsset> {
	const p = ParticleSystemAsset.defaults();
	const hot: ParticleColor = { r: 1.0, g: 0.5, b: 0.2, a: 1.0 };
	const cool: ParticleColor = { r: 0.9, g: 0.28, b: 0.1, a: 1.0 };
	const gray: ParticleColor = { r: 0.415, g: 0.415, b: 0.415, a: 0.22 };
	const black: ParticleColor = { r: 0.0, g: 0.0, b: 0.0, a: 0.22 };
	const flame: ParticleSystemAsset = {
		...p, simTarget: target,
		main: {
			...p.main, duration: 1.0, maxParticles: 42 + ROOM, startLifetime: constantCurve(1.0), startSpeed: constantCurve(0.0),
			simulationSpace: SimulationSpace.World, startSize3D: true, startSizeX: constantCurve(0.3255),
			startSizeY: constantCurve(0.3135), startRotationZ: twoConstants(0.0, 1.5707964),
		},
		emission: { ...p.emission, rateOverTime: constantCurve(42.0) },
		shape: { ...p.shape, shapeType: ShapeType.Sphere, radius: 0.16 },
		forceOverLifetime: { ...p.forceOverLifetime, enabled: true, y: constantCurve(2.4), space: SimulationSpace.World },
		noise: {
			...p.noise, enabled: CONTROL != 3 || target != SimTarget.Gpu, strengthX: constantCurve(0.5), damping: false,
			frequency: Math.abs(shaderNoiseScale(1.0)) as float32,
			positionAmount: curveOf(1.0, { keys: [key(0.243682, 0.0), key(1.0, 1.0)] }),
		},
		sizeOverLifetime: {
			...p.sizeOverLifetime, enabled: true, x: curveOf(1.0, { keys: [
				key(0.0, 0.0), key(0.231164, 1.0), { ...key(0.640411, 0.407905), inSlope: -1.4431, outSlope: -1.4431 },
				{ ...key(1.0, 0.0), inSlope: -0.159099 },
			] }),
		},
		colorOverLifetime: {
			enabled: true, color: gradientOf({ ...solidGradient(hot), colorKeys: [{ time: 0.0, color: hot }, { time: 1.0, color: cool }] }),
		},
	};
	const smoke: ParticleSystemAsset = {
		...flame,
		main: {
			...flame.main, duration: 3.0, maxParticles: 64 + ROOM, startLifetime: constantCurve(3.0), startSizeX: constantCurve(0.261),
			startSizeY: constantCurve(0.251),
		},
		emission: { ...flame.emission, rateOverTime: constantCurve(21.333334) },
		shape: { ...flame.shape, radius: 0.24, position: vec3(0.0, -0.00397, 0.0) },
		forceOverLifetime: { ...flame.forceOverLifetime, y: constantCurve(0.8) },
		sizeOverLifetime: {
			...flame.sizeOverLifetime, x: curveOf(1.0, { keys: [
				key(0.0, 0.0), key(0.25, 1.0), { ...key(0.587329, 0.501806), inSlope: -3.14482, outSlope: -3.14482 }, key(1.0, 0.0),
			] }),
		},
		colorOverLifetime: {
			enabled: true,
			color: gradientOf({ ...solidGradient(gray), colorKeys: [{ time: 0.0, color: black }, { time: 1.0, color: gray }] }),
		},
		noise: {
			...flame.noise, frequency: Math.abs(shaderNoiseScale(5.0)) as float32,
			positionAmount: curveOf(1.0, { keys: [key(0.0, 0.0), key(1.0, 1.0)] }),
		},
	};
	const sparks: ParticleSystemAsset = {
		...flame,
		main: {
			...flame.main, duration: 2.0, maxParticles: 24 + ROOM, startLifetime: constantCurve(2.0), startSpeed: twoConstants(2.0, 4.0),
			startSizeX: constantCurve(0.0434), startSizeY: constantCurve(0.0418),
		},
		emission: { ...flame.emission, rateOverTime: constantCurve(12.0) },
		shape: {
			...flame.shape, shapeType: ShapeType.Cone, radius: 0.4, angle: 45.0, rotation: vec3(-90.0, 0.0, 0.0),
			position: vec3(0.01892, 1.08946, 0.00049),
		},
		forceOverLifetime: { ...flame.forceOverLifetime, y: constantCurve(2.0) },
		limitVelocityOverLifetime: {
			...flame.limitVelocityOverLifetime, enabled: true, limit: constantCurve(100.0), drag: twoConstants(0.0, 2.0),
		},
		sizeOverLifetime: {
			...flame.sizeOverLifetime, x: curveOf(1.0, { keys: [key(0.0, 0.0), key(0.183219, 1.0), key(0.732877, 1.0), key(1.0, 0.0)] }),
		},
		colorOverLifetime: { enabled: true, color: constantColor({ r: 0.8157, g: 0.4431, b: 0.02943, a: 1.0 }) },
		noise: { ...smoke.noise, positionAmount: curveOf(1.0, { keys: [key(0.0, 0.0), key(0.350498, 1.0), key(1.0, 1.0)] }) },
	};
	return [flame, smoke, sparks];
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

function openTorch(target: SimTarget): void {
	systems = [];
	torchStreams = [];
	for (const asset of torchOf(target)) {
		const sys = played(asset, FOOT);
		const stream = addParticleStream(context, sys, VertexLayout.ParticleVisual);
		if (!stream.ok) { fail("a torch's stream was refused"); unreachable; }
		torchStreams.push(stream.value);
		systems.push(sys);
	}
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
	forward = depthAsAsked(made.value);
	const white = addTexture(context, { pixels: [0xFFFFFFFF], width: 1, height: 1, filter: FilterMode.Nearest, wrap: Wrap.Clamp });
	const looks = reserveUniforms(context, BILLBOARD_UNIFORM_SLOT, BILLBOARD_UNIFORM_LENGTH);
	const fire = reserveUniforms(context, BILLBOARD_UNIFORM_SLOT, BILLBOARD_UNIFORM_LENGTH);
	const block = reserveUniforms(context, MATERIAL_UNIFORM_SLOT, UNLIT_MATERIAL_UNIFORM_LENGTH);
	if (!white.ok || !looks.ok || !fire.ok || !block.ok) { fail("a texture or block was refused"); unreachable; }
	const wroteLooks = writeUniforms(context, looks.value, [1, 1, 1, 1, 0, 0, 0, 0] as Vec<float32>);
	const wroteFire = writeUniforms(context, fire.value, [1, 1, 1, 1, 0, 0, 0, 0] as Vec<float32>);
	const wroteBlock = writeUniforms(context, block.value, [0, 0, 0, 0, 1, 1, 1, 1] as Vec<float32>);
	if (!wroteLooks.ok || !wroteFire.ok || !wroteBlock.ok) { fail("a uniform write was refused"); }
	const a = addMaterial(context, {
		...Material.ofKind(Program.ParticleVisual, MaterialKind.Alpha), texture: white.value, uniforms: looks.value,
	});
	const b = addMaterial(context, {
		...Material.ofKind(Program.UnlitTextured, MaterialKind.Opaque), texture: white.value, uniforms: block.value,
	});
	const c = addMaterial(context, {
		...Material.ofKind(Program.ParticleVisual, MaterialKind.Add), texture: white.value, uniforms: fire.value,
	});
	if (!a.ok || !b.ok || !c.ok) { fail("a material was refused"); unreachable; }
	burning = c.value;
	blended = a.value;
	solid = b.value;
	boxMeshes = [
		boxMesh({ red: 0.1, green: 1.0, blue: 0.2, alpha: 1.0 }, vec3(1.0, 1.0, 1.0)),
		boxMesh({ red: 1.0, green: 0.2, blue: 0.9, alpha: 1.0 }, vec3(0.6, 1.4, 0.6)),
	];
	floorMesh = boxMesh({ red: 0.5, green: 0.5, blue: 0.5, alpha: 1.0 }, vec3(8.0, 0.2, 8.0));
	if (TORCH_ALONE) {
		phase = 3;
		openTorch(SimTarget.Cpu);
		return;
	}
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
	draw(items, faced(0.02));
}

function faced(worldPerTexel: float32): CameraView {
	const camera: Camera3D = {
		position: EYE, yaw: 0.0, pitch: 0.0, nearPlane: 0.1, farPlane: 10.0,
		projection: { kind: ProjectionKind.Orthographic, worldPerTexel, snap: false },
	};
	const view = camera.resolve(WIDTH, HEIGHT);
	if (!view.ok) { fail("the camera was refused"); unreachable; }
	return view.value;
}

function torchFrame(material: MaterialId): void {
	let items: Vec<DrawItem> = [];
	for (let i = 0; i < 3; i++) {
		let sys = systems[i];
		if (!updateSystem(sys, STEP, translation(FOOT.x, FOOT.y, FOOT.z)).ok) { fail("update refused"); }
		systems[i] = sys;
		const drawn = writeParticleStream(context, torchStreams[i], writer, sys, EYE, FORWARD);
		if (!drawn.ok) { fail(`the torch was refused: ${drawn.error}`); }
		items.push({ mesh: torchStreams[i], material, world: identity() });
	}
	draw(items, faced(0.0125));
}

function pixels(): Vec<int64> {
	if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
	let out: Vec<int64> = [];
	for (let y = 0; y < HEIGHT; y++) {
		for (let x = 0; x < WIDTH; x++) { out.push(voidCapturePixel(0, x, y)); }
	}
	return out;
}

// The pixels of columns `from` to `to` that show something in either picture, and those the two draw apart.
function held(what: string, a: Vec<int64>, b: Vec<int64>, from: int32, to: int32, least: int32): void {
	const grey: int64 = a[0];
	let shown: int32 = 0;
	let apart: int32 = 0;
	for (let y = 0; y < HEIGHT; y++) {
		for (let x = from; x < to; x++) {
			const p: int64 = a[y * WIDTH + x];
			const q: int64 = b[y * WIDTH + x];
			if (p != grey || q != grey) { shown++; }
			let off = false;
			for (let shift: int64 = 8; shift <= 24; shift += 8) {
				const d = ((p >> shift) & 255) - ((q >> shift) & 255);
				off = off || d > 12 || d < -12;
			}
			if (off) { apart++; }
		}
	}
	console.log(`particle scene: ${what}: ${shown} pixels shown, ${apart} apart`);
	if (shown < least) { fail(`the ${what} are hardly drawn`); }
	if (apart * 100 > shown) { fail(`the ${what} differ`); }
}

function compare(onGpu: Vec<int64>): void {
	const names: string[] = ["puffs between the targets", "sparks between the targets", "boxes between the targets"];
	for (let part = 0; part < 3; part++) {
		held(names[part], onCpu, onGpu, part * WIDTH / 3, (part + 1) * WIDTH / 3, 1500);
	}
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

when (webgl2 || webgpu) {
	const BROWSER: boolean = true;
	function recorded(): Vec<int64> { return onCpu; }
	function landed(): void {}
} else {
	import { loadImageFile } from "../../src/assets/imageFile";
	import { doorReadBuffer } from "../../src/gpu/doorGpu";
	import { PARTICLE_COLUMNS, POS_Y } from "../../src/particles/columns";
	import { COUNTERS, COUNT_ALIVE, aliveList, columnsBuffer, countersBuffer } from "../../src/particles/gpuExecutor";
	import { gpuTargetOf } from "../../src/particles/system";
	import { bitcastU32toF32 } from "../../src/shader/std";
	const BROWSER: boolean = false;

	function recorded(): Vec<int64> {
		const picture = loadImageFile(TORCH_PICTURE);
		if (picture.width != WIDTH || picture.height != HEIGHT) { fail(`${TORCH_PICTURE} is ${picture.width} by ${picture.height}`); }
		let out: Vec<int64> = [];
		for (const p of picture.pixels) {
			out.push(((p & 255) as int64 << 24) | (((p >> 8) & 255) as int64 << 16) | (((p >> 16) & 255) as int64 << 8) | ((p >> 24) as int64));
		}
		return out;
	}

	function words(buffer: uint32, count: int32): Vec<uint32> {
		let bytes: Vec<uint8> = new Array(count * 4);
		if (doorReadBuffer(buffer as BufferId, bytes) != 1) { fail("a buffer readback failed"); }
		let out: Vec<uint32> = [];
		for (let i = 0; i < count; i++) {
			out.push((bytes[i * 4] as uint32) | ((bytes[i * 4 + 1] as uint32) << 8) |
				((bytes[i * 4 + 2] as uint32) << 16) | ((bytes[i * 4 + 3] as uint32) << 24));
		}
		return out;
	}

	function landed(): void {
		const sim = gpuTargetOf(systems[0]);
		const count = words(sim.countersBuffer(), COUNTERS)[COUNT_ALIVE] as int32;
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
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("framebuffer size changed"); }
	const material: MaterialId | null = blended;
	const opaque: MaterialId | null = solid;
	if (material === null || opaque === null) { unreachable; }
	const added: MaterialId | null = burning;
	if (added === null) { unreachable; }
	if (phase < 2) { sceneFrame(material, opaque); } else if (phase == 2) { fallFrame(material, opaque); } else { torchFrame(added); }
	frameCount = frameCount + 1;
	if (frameCount < (phase < 2 ? FRAMES : phase == 2 ? FALL_FRAMES : TORCH_FRAMES)) { return; }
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
		if (BROWSER) {
			phase = 2;
			openTorch(SimTarget.Cpu);
		} else {
			systems = [played(fallingOf(), vec3(0.0, 0.6, 0.0))];
			const stream = addParticleStream(context, systems[0], VertexLayout.ParticleVisual);
			if (!stream.ok) { fail("the falling stream was refused"); unreachable; }
			puffs = stream.value;
		}
	} else if (phase == 2) {
		landed();
		let fallen = systems[0];
		closeGpuTarget(fallen);
		systems[0] = fallen;
		openTorch(SimTarget.Cpu);
	} else if (phase == 3) {
		const lit = pixels();
		if (RECORD) {
			console.log(`particle scene: ${TORCH_PICTURE} written ${voidCaptureWritePng(0, TORCH_PICTURE)}`);
			voidCaptureExit(0);
		}
		const _saved = voidCaptureWritePng(0, "particleTorchCpu.png");
		if (BROWSER) { onCpu = lit; }
		held("CPU's torch and its picture", recorded(), lit, 0, WIDTH, 1500);
		openTorch(SimTarget.Gpu);
	} else {
		const lit = pixels();
		const _saved = voidCaptureWritePng(0, "particleTorchGpu.png");
		held("GPU's torch and its picture", recorded(), lit, 0, WIDTH, 1500);
		console.log("PASS particle scene: both targets draw one picture" + (BROWSER ? "" : ", the depth buffer holds what falls on it, and the torch burns as recorded"));
		voidCaptureExit(0);
	}
	phase = phase + 1;
	frameCount = 0;
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
