import { gfxSetup } from "../../src/host/gpu";
import { RenderState } from "../../src/gpu/state";
import { Vec3, linearToSrgb, vec3 } from "../../src/math/math3d";
import { LoadState, settleLoads } from "../../src/loader/load";
import { GltfMaterialImport } from "../../src/void3d/gltf";
import { GltfEntry, loadGltfFile } from "../../src/void3d/gltfLoad";
import { addGltfAssets, addGltfNodes } from "../../src/void3d/gltfScene";
import { LIGHT_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH } from "../../src/void3d/gpu3d";
import { DrawContext, DrawItem } from "../../src/void3d/draw";
import { usePhysicalMaterials } from "../../src/void3d/physicalMaterial";
import { setCameraPosition } from "../../src/void3d/renderer";
import {
	Scene3D, collectLights, findByName, refresh, setAmbient, setVisible,
} from "../../src/void3d/scene";
import { Camera3D, CameraView, ProjectionKind } from "../../src/void3d/camera";
import { FORWARD_UNIFORM_LENGTH, ForwardRenderer, renderFrame } from "../../src/void3d/forwardRenderer";
import { voidCaptureBackend, voidCaptureExit, voidCaptureGrab, voidCapturePixel } from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

// The materials of physicalPanels.gltf against three.js, which draws the same document in
// web/physicalThree.html. That page says what makes the two scenes equal and where they cannot be.
interface Compared {
	name: string;
	within: int32;
	because: string;
}

interface Drawn {
	name: string;
	drew: int32[];
}

// `within`: how far apart a double-precision model of both programs puts them at these points, rounded
// up, and 2 more for the two roundings to 8 bits.
const MATERIALS: Compared[] = [
	{ name: "control", within: 3, because: "the stock program's visibility term and no multiple scattering" },
	{ name: "metal", within: 52, because: "the stock program reflects no ambient light, 34 of it, and its visibility term" },
	{ name: "clearcoat", within: 3, because: "a curve in place of the DFG table" },
	{ name: "sheen", within: 3, because: "a curve in place of the DFG table" },
	{ name: "specular", within: 3, because: "a curve in place of the DFG table" },
	{ name: "iridescence", within: 4, because: "a curve in place of the DFG table, under a film's strong F0" },
	{ name: "anisotropy", within: 3, because: "a curve in place of the DFG table" },
	{ name: "transmission", within: 3, because: "a curve in place of the DFG table, the scene's copy in 8 bits" },
	{ name: "dispersion", within: 5, because: "a curve in place of the DFG table, at its least roughness" },
];

// Printed by web/physicalThree.html with three.js 61de141: red, green, blue at each of COLUMNS.
const THREE_DREW: Drawn[] = [
	{ name: "control", drew: [113, 83, 61, 160, 118, 88, 174, 129, 97, 172, 128, 96, 173, 129, 96] },
	{ name: "metal", drew: [81, 56, 39, 132, 93, 65, 248, 178, 128, 201, 143, 102, 120, 85, 61] },
	{ name: "clearcoat", drew: [112, 83, 63, 159, 119, 90, 211, 181, 162, 176, 136, 109, 162, 122, 93] },
	{ name: "sheen", drew: [145, 109, 114, 159, 118, 90, 174, 131, 101, 171, 128, 99, 175, 131, 116] },
	{ name: "specular", drew: [112, 82, 60, 159, 118, 86, 219, 168, 123, 180, 135, 98, 171, 127, 94] },
	{ name: "iridescence", drew: [51, 57, 68, 87, 84, 87, 187, 183, 138, 103, 119, 106, 84, 87, 108] },
	{ name: "anisotropy", drew: [116, 88, 68, 168, 129, 103, 188, 149, 123, 171, 126, 94, 173, 128, 96] },
	{ name: "transmission", drew: [169, 121, 77, 176, 130, 89, 207, 172, 145, 101, 160, 189, 95, 152, 180] },
	{ name: "dispersion", drew: [237, 134, 89, 240, 135, 89, 251, 158, 122, 89, 135, 89, 89, 158, 89] },
];

when (emcc) { const FILE = "physicalPanels.gltf"; } else { const FILE = "tests/fixtures/gltf/physicalPanels.gltf"; }
const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const COLUMNS: int32[] = [42, 101, 160, 219, 278];
const ROW: int32 = 109;
const EYE: Vec3 = vec3(0.0, 0.0, 3.0);
const AMBIENT_LINEAR: float32 = 0.1;
const context: DrawContext = DrawContext.withGrowingUniforms(FORWARD_UNIFORM_LENGTH);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = makeForward();
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let entry: GltfEntry | null = null;
let mounted = false;
let shown: int32 = 0;
let apart: int32 = 0;
let done = false;

function makeForward(): ForwardRenderer {
	const made = ForwardRenderer.create(context, { x: 0.0, y: 0.0, z: 0.0, w: 1.0 });
	if (made.ok) { return made.value; }
	unreachable;
}

function finish(message: string, code: int32): void {
	console.log(message);
	done = true;
	voidCaptureExit(code);
}

function fail(why: string): void { finish(`FAIL physical materials: ${why}`, 1); }

function init(): void {
	gfxSetup();
	if (voidCaptureBackend() == 0) { fail("no capture backend"); return; }
	usePhysicalMaterials();
	const ambient: float32 = linearToSrgb(AMBIENT_LINEAR);
	setAmbient(scene, vec3(ambient, ambient, ambient));
	setCameraPosition(forward.core, EYE);
	entry = loadGltfFile(FILE, GltfMaterialImport.Pbr);
}

function viewOf(): CameraView {
	const camera: Camera3D = {
		position: EYE, yaw: 0.0, pitch: 0.0, nearPlane: 0.5, farPlane: 10.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 1.0471975512 },
	};
	const view = camera.resolve(WIDTH, HEIGHT);
	if (view.ok) { return view.value; }
	unreachable;
}

function mount(loaded: GltfEntry): void {
	const data = loaded.data;
	if (data === null) { fail("a ready entry has no data"); return; }
	const assets = addGltfAssets(context, data, {
		pass: RenderState.defaults(), block: [0.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0],
	});
	if (!assets.ok) { fail(`the model was refused: ${assets.error.toString()}`); return; }
	const added = addGltfNodes(scene, scene.rootId(), data, assets.value.bindings);
	if (!added.ok) { fail(`the model's nodes were refused: ${added.error.toString()}`); }
	mounted = true;
}

function showOnly(name: string): void {
	for (const material of MATERIALS) {
		const node = scene.findByName(scene.rootId(), material.name);
		if (!node.ok) { fail(`${FILE} has no node "${material.name}"`); return; }
		setVisible(scene, node.value, material.name == name);
	}
}

function draw(view: CameraView): void {
	const _count = refresh(scene, items);
	if (!collectLights(scene, lights).ok) { unreachable; }
	view.writeCameraBlock(cameraValues);
	const drawn = renderFrame(forward, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!drawn.ok) { fail(`forward refused: ${drawn.error.toString()}`); return; }
	if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
}

function readPanels(): int32[] {
	const channels: int32[] = [];
	for (const x of COLUMNS) {
		const rgb: int64 = voidCapturePixel(0, x, ROW) >> 8;
		channels.push(((rgb >> 16) & 0xFF) as int32);
		channels.push(((rgb >> 8) & 0xFF) as int32);
		channels.push((rgb & 0xFF) as int32);
	}
	return channels;
}

function compare(material: Compared, drew: int32[]): void {
	const row = THREE_DREW.find((each: Drawn): boolean => each.name == material.name);
	if (row === undefined) {
		console.log(`physical materials: ${material.name} drew ${drew.join(", ")}`);
		return;
	}
	if (row.drew.length != drew.length) { fail(`the table's ${material.name} has ${row.drew.length} numbers`); return; }
	let most: int32 = 0;
	for (let i = 0; i < drew.length; i++) { most = Math.max(most, Math.abs(drew[i] - row.drew[i])) as int32; }
	const said = `${material.name} is ${most} of 255 from three.js, ${material.within} allowed (${material.because}):` +
		` drew ${drew.join(", ")}, three.js ${row.drew.join(", ")}`;
	if (most > material.within) {
		apart++;
		console.log(`FAIL physical materials: ${said}`);
	} else {
		console.log(`physical materials: ${said}`);
	}
}

function frame(): void {
	const loaded = entry;
	if (loaded === null || done) { return; }
	const _waiting = settleLoads();
	const view = viewOf();
	if (loaded.loadState() == LoadState.Pending) { draw(view); return; }
	if (loaded.state == LoadState.Failed) { fail(loaded.error); return; }
	if (!mounted) { mount(loaded); }
	if (done) { return; }
	const material = MATERIALS[shown];
	showOnly(material.name);
	if (done) { return; }
	draw(view);
	if (done) { return; }
	compare(material, readPanels());
	if (done) { return; }
	shown++;
	if (shown < (MATERIALS.length as int32)) { return; }
	const missing = MATERIALS.filter((each: Compared): boolean =>
		!THREE_DREW.some((row: Drawn): boolean => row.name == each.name));
	if (missing.length > 0) {
		const names = missing.map((each: Compared): string => each.name).join(", ");
		fail(`THREE_DREW has no row for ${names}: run physicalThree.html first`);
		return;
	}
	if (apart > 0) { fail(`${apart} of ${MATERIALS.length} materials are not as three.js draws them`); return; }
	finish(`PASS physical materials: ${MATERIALS.length} as three.js draws them`, 0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
