import { gfxSetup } from "../../src/host/gpu";
import { Vec4, normalized, quatBetween, vec3 } from "../../src/math/math3d";
import { RenderState } from "../../src/gpu/state";
import { GltfData, addMesh, identityTransform } from "../../src/void3d/gltf/data";
import { addGltfAssets, addGltfNodes, closeGltfAssets } from "../../src/void3d/gltfScene";
import { generateLevels } from "../../src/void3d/generatedLevels";
import { MeshData, Rgba, addTorus, stride, triangleCount, vertexCount } from "../../src/void3d/meshData";
import {
	MATERIAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import { DrawContext, DrawItem } from "../../src/void3d/draw";
import {
	LightInstance, LightKind, Scene3D, Transform3D, addLightNode, collectLights, refresh, setAmbient,
} from "../../src/void3d/scene";
import { Camera3D, CameraView, ProjectionKind } from "../../src/void3d/camera";
import { ForwardRenderer, FORWARD_UNIFORM_LENGTH, renderFrame } from "../../src/void3d/forwardRenderer";
import {
	voidCaptureBackend, voidCaptureGrab, voidCapturePixel, voidCaptureEnvInt, voidCaptureExit,
} from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const BLACK: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
// The eye's distance at which the sphere around the ring, 1.45 wide, fills more than half the
// screen's height, less, and less than a quarter.
const DISTANCES: Vec<float32> = [3.0, 9.0, 20.0];
const LEVEL_COLOURS: Vec<string> = ["white", "red", "blue"];
const COLOUR_AT: int32 = 6;
// A channel that differs by more counts; the share is of the pixels the full ring covers.
const TOLERANCE: int64 = 48;
const MOST_DIFFERENT: float64 = 0.1;
// 1 draws the last level with a quarter of its triangles, 2 makes no levels.
const control: int32 = voidCaptureEnvInt("VOID_GENERATED_LEVELS_CONTROL", 0);
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + 4 * MATERIAL_UNIFORM_LENGTH,
);
const forward: ForwardRenderer = makeForward();
const full: Scene3D = Scene3D.create(context);
const leveled: Scene3D = Scene3D.create(context);
// The leveled ring again, its second level red and its last blue.
const marked: Scene3D = Scene3D.create(context);
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;
let picture: int32 = 0;
let triangles: Vec<int32> = [];

function fail(message: string): void {
	console.log(`FAIL generated levels: stage ${stage}: ${message}`);
	voidCaptureExit(1);
}

function makeForward(): ForwardRenderer {
	const made = ForwardRenderer.create(context, BLACK);
	if (made.ok) { return made.value; }
	unreachable;
}

function ring(): GltfData {
	let mesh: MeshData = MeshData.empty();
	if (!addTorus(mesh, 0.7, 0.3, WHITE, 64, 32).ok) { unreachable; }
	let data: GltfData = {
		skins: [], skinMeshes: [], morphs: [], meshes: [], meshMaterials: [], materials: [],
		textures: [], nodes: [], sceneRoots: [0], animations: [],
	};
	const _mesh: int32 = addMesh(data, move mesh, -1);
	data.nodes.push({ name: "ring", mesh: 0, local: identityTransform(), children: [] });
	return data;
}

function fill(scene: Scene3D, data: GltfData): void {
	const assets = addGltfAssets(context, data, {
		pass: RenderState.defaults(), block: [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0],
	});
	if (!assets.ok) { fail(`assets ${assets.error.toString()}`); unreachable; }
	const added = addGltfNodes(scene, scene.rootId(), data, assets.value.bindings);
	if (!added.ok) { fail(`nodes ${added.error.toString()}`); unreachable; }
	closeGltfAssets(assets.value);
	const sun: LightInstance = {
		kind: LightKind.Directional, color: vec3(1.0, 1.0, 1.0), radius: 0.0, power: 1.0, priority: 0,
	};
	const _sun = addLightNode(scene, scene.rootId(), {
		...Transform3D.identity(),
		rotation: quatBetween(vec3(0.0, 0.0, 1.0), vec3(-0.4, -1.0, -0.6).normalized()),
	}, sun);
	setAmbient(scene, vec3(0.2, 0.2, 0.2));
}

function levels(): GltfData {
	let data: GltfData = ring();
	if (control != 2) {
		const made = generateLevels(data, [{ keep: 0.25, maxError: 0.05 }, { keep: 0.12, maxError: 0.1 }]);
		if (!made.ok || made.value != 1 || data.meshes.length != 3) { fail("the ring got no two levels"); }
	}
	if (control == 1) {
		const last = data.meshes.length - 1;
		data.meshes[last].indices.length = data.meshes[last].indices.length / 12 * 3;
	}
	return data;
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	gfxSetup();
	fill(full, ring());
	let data: GltfData = levels();
	for (const mesh of data.meshes) { triangles.push(mesh.triangleCount()); }
	fill(leveled, data);
	for (let level = 1; level < data.meshes.length; level++) {
		const width: int32 = data.meshes[level].stride();
		for (let vertex = 0; vertex < data.meshes[level].vertexCount(); vertex++) {
			for (let channel = 0; channel < 3; channel++) {
				if (channel != (level == 1 ? 0 : 2)) {
					data.meshes[level].vertices[vertex * width + COLOUR_AT + channel] = 0.0;
				}
			}
		}
	}
	fill(marked, data);
}

function viewFrom(distance: float32): CameraView {
	const camera: Camera3D = {
		position: vec3(0.0, distance * 0.6, distance * 0.8), yaw: 0.0, pitch: 0.6435, nearPlane: 0.1,
		farPlane: 64.0, projection: { kind: ProjectionKind.Perspective, fovY: 0.7 },
	};
	const resolved = camera.resolve(WIDTH, HEIGHT);
	if (resolved.ok) { return resolved.value; }
	unreachable;
}

function far(a: int64, b: int64, shift: int64): boolean {
	const difference: int64 = ((a >> shift) & 255) - ((b >> shift) & 255);
	return difference > TOLERANCE || difference < -TOLERANCE;
}

function compare(): void {
	let covered: int32 = 0;
	let different: int32 = 0;
	let red: int64 = 0;
	let green: int64 = 0;
	let blue: int64 = 0;
	for (let y = 0; y < HEIGHT; y++) {
		for (let x = 0; x < WIDTH; x++) {
			const wanted: int64 = voidCapturePixel(0, x, y) >> 8;
			const drawn: int64 = voidCapturePixel(1, x, y) >> 8;
			if (wanted != 0) { covered++; }
			if (far(wanted, drawn, 16) || far(wanted, drawn, 8) || far(wanted, drawn, 0)) { different++; }
			const mark: int64 = voidCapturePixel(2, x, y) >> 8;
			red += (mark >> 16) & 255;
			green += (mark >> 8) & 255;
			blue += mark & 255;
		}
	}
	const share: float64 = (different as float64) / (covered as float64);
	const colour: string = green > 0 ? "white" : red > 0 ? "red" : blue > 0 ? "blue" : "nothing";
	console.log(`generated levels: stage ${stage}, the ${colour} level of ${triangles.join(", ")} ` +
		`triangles, ${different} of ${covered} pixels differ`);
	if (covered < 200) { fail(`the ring covers ${covered} pixels`); }
	if (share > MOST_DIFFERENT) { fail(`${different} of ${covered} pixels differ from the full ring`); }
	if (colour != LEVEL_COLOURS[stage]) { fail(`the level drawn is ${colour}, not ${LEVEL_COLOURS[stage]}`); }
}

function frame(): void {
	const scene: Scene3D = picture == 0 ? full : picture == 1 ? leveled : marked;
	const _count: int32 = refresh(scene, items);
	const view: CameraView = viewFrom(DISTANCES[stage]);
	view.writeCameraBlock(cameraValues);
	if (!collectLights(scene, lights).ok) { unreachable; }
	const drawn = renderFrame(forward, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!drawn.ok) { fail(`renderer ${drawn.error.toString()}`); unreachable; }
	if (voidCaptureGrab(picture) == 0) { fail("readback failed"); }
	picture++;
	if (picture < 3) { return; }
	picture = 0;
	compare();
	stage++;
	if (stage < DISTANCES.length) { return; }
	console.log("PASS generated levels: a coarser level at each distance, the picture kept");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
