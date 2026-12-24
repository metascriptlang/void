// A smooth floor before a wall half red and half green, in an HDR frame with setSsr: the floor
// shows the wall's colour at the place its mirror does, a rough one its own, and one between a blur
// of both halves. VOID_SSR_OFF=1 sets none and the floor is one colour.
import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec3, Vec4, identity, vec3 } from "../../src/math/math3d";
import { RenderState } from "../../src/gpu/state";
import { MeshData, Rgba, addQuad, stride, vertexCount } from "../../src/void3d/meshData";
import { MorphData, MorphTarget, create as createMorph } from "../../src/void3d/morphGeometry";
import { Material, MaterialKind, Phase, pbrBlock } from "../../src/void3d/material";
import {
	Program,
	ProgramKey,
	MATERIAL_UNIFORM_SLOT,
	MATERIAL_UNIFORM_LENGTH,
	PBR_MATERIAL_UNIFORM_LENGTH,
	PBR_ROUGHNESS,
	VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext,
	DrawItem,
	MaterialId,
	addMeshData,
	addMaterial,
	reserveUniforms,
	writeUniforms,
} from "../../src/void3d/draw";
import { UniformBlock } from "../../src/void3d/material";
import { setCameraPosition, setCameraView } from "../../src/void3d/renderer";
import { MATERIAL_SOLID } from "../../src/void3d/materialBlock";
import { SsrSettings, setSsr } from "../../src/void3d/ssr";
import {
	ForwardRenderer,
	FORWARD_HDR_UNIFORM_LENGTH,
	renderFrame,
} from "../../src/void3d/forwardRenderer";
import { Camera3D, CameraView, ProjectionKind } from "../../src/void3d/camera";
import { LowResView } from "../../src/void3d/blit";
import {
	Scene3D,
	Transform3D,
	addMorphMeshNode,
	bindSceneMorph,
	refresh,
} from "../../src/void3d/scene";
import {
	voidCaptureBackend,
	voidCaptureGrab,
	voidCapturePixel,
	voidCaptureEnvInt,
	voidCaptureExit,
} from "../capture/capture.h";
import { accepted } from "../harness/accepted";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32,
	h: int32,
	sampleCount: int32,
	highDpi: int32,
	init: () => void,
	frame: () => void,
): void;

struct Stage {
	name: string;
	roughness: float32;
	morphed: boolean;
}

const WIDTH: int32 = 321;
const HEIGHT: int32 = 240;
const SCREEN: LowResView = { width: WIDTH, height: HEIGHT, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const BLACK: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
const EYE: Vec3 = { x: 0.0, y: 1.5, z: 4.0 };
const WALL_Z: float32 = -3.0;
const NEAR_ENOUGH: float32 = 12.0;
const FRAMES: int32 = 2;
const STAGES: Vec<Stage> = [
	{ name: "a mirror", roughness: 0.02, morphed: false },
	{ name: "a rough floor", roughness: 0.9, morphed: false },
	{ name: "a floor between", roughness: 0.45, morphed: false },
	{ name: "a mirror a morph lifts", roughness: 0.02, morphed: true },
];
const off: boolean = voidCaptureEnvInt("VOID_SSR_OFF", 0) != 0;
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_HDR_UNIFORM_LENGTH + PBR_MATERIAL_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH,
);
let forward: ForwardRenderer | null = null;
let floorBlock: UniformBlock | null = null;
let floorValues: Vec<float32> = [];
let items: Vec<DrawItem> = [];
let floors: Vec<DrawItem> = [];
let lifted: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;
let frames: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL ssr: ${STAGES[stage].name}${off ? " off" : ""}: ${message}`);
	voidCaptureExit(1);
}

function quad(
	a: Vec3,
	b: Vec3,
	c: Vec3,
	d: Vec3,
	toward: Vec3,
	color: Rgba,
	material: MaterialId,
): void {
	let data: MeshData = MeshData.empty();
	if (!addQuad(data, a, b, c, d, toward, color).ok) {
		unreachable;
	}
	const mesh = addMeshData(context, data);
	if (!mesh.ok) {
		unreachable;
	}
	items.push({ mesh: mesh.value, material: material, world: identity(), order: 0 });
}

// The floor half a unit low, and the morph that lifts it to where the flat one is.
function liftFloor(material: MaterialId): void {
	let base: MeshData = context.meshData[items[0].mesh.index].copy();
	let sources: Vec<int32> = [];
	let lift: MorphTarget = { positions: [], normals: [], tangents: [] };
	const step: int32 = base.stride();
	for (let vertex = 0; vertex < base.vertexCount(); vertex++) {
		base.vertices[vertex * step + 1] -= 0.5;
		for (const offset of [0.0 as float32, 0.5 as float32, 0.0 as float32]) {
			lift.positions.push(offset);
		}
		sources.push(vertex);
	}
	const mesh = addMeshData(context, base.copy());
	const data = MorphData.createMorph(
		[
			{
				base: base,
				sourceVertexCount: sources.length as int32,
				sourceVertices: sources,
				targets: [lift],
			},
		],
		1,
	);
	if (!mesh.ok || !data.ok) {
		unreachable;
	}
	const scene: Scene3D = Scene3D.create(context);
	const morph = bindSceneMorph(data.value, [1.0]);
	if (
		!morph.ok ||
		!addMorphMeshNode(
			scene,
			scene.rootId(),
			Transform3D.identity(),
			mesh.value,
			material,
			morph.value,
			0,
		).ok
	) {
		unreachable;
	}
	const _drawn: int32 = refresh(scene, lifted);
}

function blockOf(values: Vec<float32>): UniformBlock {
	const block = reserveUniforms(context, MATERIAL_UNIFORM_SLOT, values.length as int32);
	if (!block.ok || !writeUniforms(context, block.value, values).ok) {
		unreachable;
	}
	return block.value;
}

function floorMaterial(): MaterialId {
	const key: ProgramKey = ProgramKey.of(Program.Lit).withPbr();
	const made = pbrBlock(key, { metalness: 0.0, roughness: 0.5, occlusion: 1.0 });
	if (!made.ok) {
		unreachable;
	}
	floorValues = made.value;
	const block = blockOf(floorValues);
	floorBlock = block;
	const added = addMaterial(context, {
		...Material.keyed(key, RenderState.defaults(), Phase.Opaque),
		uniforms: block,
	});
	if (!added.ok) {
		unreachable;
	}
	return added.value;
}

function wallMaterial(): MaterialId {
	const block = blockOf([0.0, 0.0, MATERIAL_SOLID, 0.0, 1.0, 1.0, 1.0, 1.0]);
	const added = addMaterial(context, {
		...Material.ofKind(Program.Lit, MaterialKind.Opaque),
		uniforms: block,
	});
	if (!added.ok) {
		unreachable;
	}
	return added.value;
}

function viewOf(): CameraView {
	const camera: Camera3D = {
		position: EYE,
		yaw: 0.0,
		pitch: 0.25,
		orientation: null,
		nearPlane: 0.5,
		farPlane: 40.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 1.1 },
	};
	return accepted(camera.resolve(WIDTH, HEIGHT), "the camera");
}

function settings(): SsrSettings {
	return {
		...SsrSettings.defaults(),
		fadeInExponent: 0.0,
		fadeOutExponent: 0.0,
		marginSize: 0.0,
	};
}

function init(): void {
	if (voidCaptureBackend() == 0) {
		voidCaptureExit(3);
	}
	gfxSetup();
	const made = ForwardRenderer.createHdr(context, BLACK);
	if (!made.ok) {
		fail(`createHdr was refused: ${made.error.toString()}`);
	}
	if (!made.ok) {
		unreachable;
	}
	forward = made.value;
	const floor = floorMaterial();
	const wall = wallMaterial();
	quad(
		vec3(-6.0, 0.0, 4.0),
		vec3(6.0, 0.0, 4.0),
		vec3(6.0, 0.0, WALL_Z),
		vec3(-6.0, 0.0, WALL_Z),
		vec3(0.0, 1.0, 0.0),
		{ red: 0.05, green: 0.05, blue: 0.3, alpha: 1.0 },
		floor,
	);
	floors.push(items[0]);
	liftFloor(floor);
	quad(
		vec3(-6.0, 0.0, WALL_Z),
		vec3(0.0, 0.0, WALL_Z),
		vec3(0.0, 4.0, WALL_Z),
		vec3(-6.0, 4.0, WALL_Z),
		vec3(0.0, 0.0, 1.0),
		{ red: 0.9, green: 0.05, blue: 0.05, alpha: 1.0 },
		wall,
	);
	quad(
		vec3(0.0, 0.0, WALL_Z),
		vec3(6.0, 0.0, WALL_Z),
		vec3(6.0, 4.0, WALL_Z),
		vec3(0.0, 4.0, WALL_Z),
		vec3(0.0, 0.0, 1.0),
		{ red: 0.05, green: 0.9, blue: 0.05, alpha: 1.0 },
		wall,
	);
	for (let i = 0; i < 3; i++) {
		lights[i] = 0.8;
	}
	if (!off && !setSsr(made.value, settings())) {
		fail("the device draws into no R32f target");
	}
	open();
}

function open(): void {
	const block = floorBlock;
	if (block === null) {
		unreachable;
	}
	items[0] = STAGES[stage].morphed ? lifted[0] : floors[0];
	floorValues[PBR_ROUGHNESS] = STAGES[stage].roughness;
	if (!writeUniforms(context, block, floorValues).ok) {
		unreachable;
	}
}

function drawnAt(point: Vec3): Vec3 {
	const at: Vec3 = viewOf().project(point, SCREEN);
	const pixel: uint32 = voidCapturePixel(0, at.x as int32, at.y as int32) as uint32;
	return vec3(
		((pixel >> 24) & 255) as float32,
		((pixel >> 16) & 255) as float32,
		((pixel >> 8) & 255) as float32,
	);
}

function mirrored(point: Vec3): Vec3 {
	const sight: Vec3 = point - EYE;
	return point + vec3(sight.x, -sight.y, sight.z).scaled((WALL_Z - point.z) / sight.z);
}

function apart(a: Vec3, b: Vec3): float32 {
	return Math.max(
		Math.abs(a.x - b.x),
		Math.max(Math.abs(a.y - b.y), Math.abs(a.z - b.z)),
	) as float32;
}

// Whether the floor at `point` shows what the wall does where it mirrors it.
function mirrors(point: Vec3): boolean {
	const floor: Vec3 = drawnAt(point);
	const wall: Vec3 = drawnAt(mirrored(point));
	console.log(
		`ssr: ${STAGES[stage].name}: the floor at ${point.x} ${point.z} drew ${floor.x} ` +
			`${floor.y} ${floor.z}, the wall there ${wall.x} ${wall.y} ${wall.z}`,
	);
	return apart(floor, wall) <= NEAR_ENOUGH;
}

function check(): void {
	const roughness: float32 = STAGES[stage].roughness;
	if (roughness == 0.45) {
		const seam: Vec3 = drawnAt(vec3(0.0, 0.0, 0.5));
		console.log(`ssr: ${STAGES[stage].name}: under the seam ${seam.x} ${seam.y} ${seam.z}`);
		if (seam.x < 60.0 || seam.y < 60.0) {
			fail("the seam's reflection is not a blur of both halves");
		}
		return;
	}
	for (const point of [
		vec3(-1.0, 0.0, 0.0),
		vec3(1.0, 0.0, 0.0),
		vec3(-0.5, 0.0, -1.5),
		vec3(1.5, 0.0, -1.5),
	]) {
		const shown: boolean = mirrors(point);
		if (roughness < 0.5 && !shown) {
			fail("the floor does not show the wall where its mirror does");
		}
		if (roughness > 0.5 && shown) {
			fail("a rough floor shows the wall");
		}
	}
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) {
		fail("the framebuffer size changed");
	}
	const renderer = forward;
	if (renderer === null) {
		unreachable;
	}
	const view: CameraView = viewOf();
	view.writeCameraBlock(cameraValues);
	setCameraPosition(renderer.core, EYE);
	setCameraView(renderer.core, view);
	const drawn = renderFrame(renderer, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!drawn.ok) {
		fail(`the frame was refused: ${drawn.error.toString()}`);
	}
	frames = frames + 1;
	if (frames < FRAMES) {
		return;
	}
	if (voidCaptureGrab(0) == 0) {
		fail("readback failed");
	}
	check();
	frames = 0;
	stage = stage + 1;
	if (stage < (STAGES.length as int32)) {
		open();
		return;
	}
	console.log("PASS ssr: a smooth floor mirrors the wall, a rough one shows its own colour");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
