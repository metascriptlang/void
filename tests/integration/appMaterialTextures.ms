import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec3, Vec4, vec3 } from "../../src/math/math3d";
import { BlendMode, FilterMode, Wrap, RenderState } from "../../src/gpu/state";
import {
	Sampler, Texture2d, Vec2f, Vec4f, cos, sin, textureSample, vec2f, vec4f,
} from "../../src/shader/std";
import { SurfaceTexel } from "../../src/void3d/shader3d";
import { AppMaterialFamily, appMaterial, blockSlot } from "../../src/void3d/appMaterial";
import {
	Material, Phase, TypedBlock, UniformBlock, withSegments, withSegmentTextures,
} from "../../src/void3d/material";
import { MeshData, MeshError, Rgba, addTexturedQuad } from "../../src/void3d/meshData";
import { TextureData, TextureId, TextureUploadError } from "../../src/void3d/texture";
import {
	Program, ProgramKey, MATERIAL_UNIFORM_SLOT, UNLIT_MATERIAL_UNIFORM_LENGTH,
	VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MeshUploadError, MaterialError,
	addMeshData, addMaterial, addTexture, reserveBlock, reserveUniforms, writeBlock, writeUniforms,
} from "../../src/void3d/draw";
import { UniformError } from "../../src/void3d/uniformPool";
import {
	Scene3D, Transform3D, NodeId3D, SceneError, LightError,
	addMeshNode, refresh, collectLights,
} from "../../src/void3d/scene";
import { Camera3D, CameraView, CameraError, ProjectionKind } from "../../src/void3d/camera";
import { LowResView } from "../../src/void3d/blit";
import {
	ForwardRenderer, ForwardError, FORWARD_UNIFORM_LENGTH, renderFrame as renderForward,
} from "../../src/void3d/forwardRenderer";
import {
	voidCaptureBackend, voidCaptureGrab, voidCapturePixel, voidCaptureExit,
} from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

// An appMaterial segment that samples two textures of its own, one through a UV turned by the
// time its block carries, drawn additive on the stock unlit row. Each quadrant's pixel is the
// segment run on the CPU over the same texels.
struct RaysBlock {
	glow: Vec4f;
}

struct RaysBindings {
	raysParams: RaysBlock;
	rays: Texture2d;
	border: Texture2d;
	raysSampler: Sampler;
}

function turnedUv(uv: Vec2f, turn: float32): Vec2f {
	const centred = uv - vec2f(0.5, 0.5);
	const c = cos(turn);
	const s = sin(turn);
	return vec2f(centred.x * c - centred.y * s, centred.x * s + centred.y * c) + vec2f(0.5, 0.5);
}

function raysTexel(surface: SurfaceTexel, b: RaysBindings): SurfaceTexel {
	const rays = textureSample(b.rays, b.raysSampler, turnedUv(surface.surfaceUv, b.raysParams.glow.x));
	const border = textureSample(b.border, b.raysSampler, surface.surfaceUv);
	return {
		texel: vec4f(rays.rgb * border.a, border.a * b.raysParams.glow.y),
		surfaceUv: surface.surfaceUv, noise: surface.noise,
	};
}

// -d:linkWhileRunning draws the same quad through the family an editor host links for its guest.
when (linkWhileRunning) {
	import { linkAppMaterial } from "../../src/void3d/appMaterialLink";
	import { glslSegmentIr } from "../../src/shader/emit";

	function linkedRays(): AppMaterialFamily {
		const made = linkAppMaterial("raysFamily", ["unlitTextured"], [glslSegmentIr(raysTexel)]);
		if (made.ok) { return made.value; }
		console.log(made.error);
		unreachable;
	}

	const raysFamily: AppMaterialFamily = linkedRays();
} else {
	appMaterial(raysFamily, ["unlitTextured"], [raysTexel]);
}

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const WORLD_PER_TEXEL: float32 = 0.02;
const HALF: float32 = 1.6;
const BLACK: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
const SCREEN: LowResView = { width: 320, height: 240, scale: 1, offsetX: 0.0, offsetY: 0.0 };
const TURN: float32 = 1.5707964;
const RAYS: Vec<uint32> = [0xFF0000FF, 0xFF00FF00, 0xFFFF0000, 0xFFFFFFFF];
const BORDER: Vec<uint32> = [0xFFFFFFFF, 0x00FFFFFF];
const FRAMES: int32 = 3;
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + UNLIT_MATERIAL_UNIFORM_LENGTH + 4,
);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = makeForward();
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL appMaterial textures: stage ${stage}: ${message}`);
	voidCaptureExit(1);
}

function makeForward(): ForwardRenderer {
	const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, BLACK);
	if (made.ok) { return made.value; }
	unreachable;
}

function uploaded(pixels: Vec<uint32>, width: int32, height: int32): TextureId {
	let shared: uint32[] = [];
	for (const p of pixels) { shared.push(p); }
	const data: TextureData = {
		pixels: shared, width: width, height: height, filter: FilterMode.Nearest, wrap: Wrap.Clamp,
	};
	const made: Result<TextureId, TextureUploadError> = addTexture(context, data);
	if (made.ok) { return made.value; }
	unreachable;
}

function cpuTexture(pixels: Vec<uint32>, width: int32, height: int32): Texture2d {
	let texels: float32[] = [];
	for (const p of pixels) {
		for (let shift = 0; shift < 32; shift += 8) {
			texels.push((((p >> (shift as uint32)) & 0xFF) as float32) / 255.0);
		}
	}
	return { width: width, height: height, texels: texels };
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	gfxSetup();
	const values: Vec<float32> = [0.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, values.length as int32);
	if (!reserved.ok) { unreachable; }
	if (!writeUniforms(context, reserved.value, values).ok) { unreachable; }
	const glow: Result<TypedBlock<RaysBlock>, UniformError> =
		reserveBlock<RaysBlock>(context, raysFamily.blockSlot());
	if (!glow.ok) { unreachable; }
	if (!writeBlock<RaysBlock>(context, glow.value, { glow: vec4f(TURN, 1.0, 0.0, 0.0) }).ok) {
		unreachable;
	}
	const rays: TextureId = uploaded(RAYS, 2, 2);
	const border: TextureId = uploaded(BORDER, 1, 2);
	const stock: Material = {
		...Material.keyed(ProgramKey.of(Program.UnlitTextured),
			RenderState.defaults().withBlendMode(BlendMode.Add), Phase.Additive),
		texture: rays, uniforms: reserved.value,
	};
	const added: Result<MaterialId, MaterialError> = addMaterial(context,
		stock.withSegments(raysFamily, glow.value.block).withSegmentTextures([rays, border]));
	if (!added.ok) { fail(`addMaterial refused: ${added.error.toString()}`); return; }
	let mesh: MeshData = MeshData.withUvs();
	const built: Result<int32, MeshError> = addTexturedQuad(
		mesh, vec3(-HALF, -HALF, 0.0), vec3(HALF, -HALF, 0.0), vec3(HALF, HALF, 0.0),
		vec3(-HALF, HALF, 0.0), vec3(0.0, 0.0, 1.0), WHITE,
	);
	if (!built.ok) { unreachable; }
	const meshId: Result<MeshId, MeshUploadError> = addMeshData(context, mesh);
	if (!meshId.ok) { unreachable; }
	const placed: Result<NodeId3D, SceneError> = addMeshNode(
		scene, scene.rootId(), Transform3D.identity(), meshId.value, added.value,
	);
	if (!placed.ok) { unreachable; }
}

function viewOf(): CameraView {
	const camera: Camera3D = {
		position: vec3(0.0, 0.0, 4.0), yaw: 0.0, pitch: 0.0,
		nearPlane: 0.1, farPlane: 10.0,
		projection: {
			kind: ProjectionKind.Orthographic, worldPerTexel: WORLD_PER_TEXEL, snap: false,
		},
	};
	const view: Result<CameraView, CameraError> = camera.resolve(WIDTH, HEIGHT);
	if (view.ok) { return view.value; }
	unreachable;
}

function near(drawn: int64, want: float32): boolean {
	return Math.abs((drawn as float32) - want * 255.0) <= 8.0;
}

// The quad's uv (0, 0) is its top-left corner (addTexturedQuad).
function check(view: CameraView): void {
	const b: RaysBindings = {
		raysParams: { glow: vec4f(TURN, 1.0, 0.0, 0.0) },
		rays: cpuTexture(RAYS, 2, 2),
		border: cpuTexture(BORDER, 1, 2),
		raysSampler: { nearest: true, wrap: Wrap.Clamp },
	};
	const corners: Vec<Vec2f> = [vec2f(0.25, 0.25), vec2f(0.75, 0.25), vec2f(0.25, 0.75), vec2f(0.75, 0.75)];
	for (const uv of corners) {
		const want = raysTexel({ texel: vec4f(1.0), surfaceUv: uv, noise: 0.0 }, b).texel;
		const added = want.rgb * want.a;
		const at: Vec3 = view.project(vec3(-HALF + uv.x * 2.0 * HALF, HALF - uv.y * 2.0 * HALF, 0.0),
			SCREEN, true);
		const rgb: int64 = voidCapturePixel(0, at.x as int32, at.y as int32) >> 8;
		console.log(`uv ${uv.x} ${uv.y}: drew ${rgb}, the segment gives ${added.x} ${added.y} ${added.z}`);
		if (!near((rgb >> 16) & 0xFF, added.x) || !near((rgb >> 8) & 0xFF, added.y) ||
			!near(rgb & 0xFF, added.z)) {
			fail(`uv ${uv.x} ${uv.y} drew ${rgb}, not the segment's colour`);
		}
	}
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("the framebuffer size changed"); }
	if (refresh(scene, items) != 1) { fail("the scene lost its mesh"); }
	const collected: Result<int32, LightError> = collectLights(scene, lights);
	if (!collected.ok) { unreachable; }
	const view: CameraView = viewOf();
	view.writeCameraBlock(cameraValues);
	const drawn: Result<int32, ForwardError> =
		renderForward(forward, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!drawn.ok) { fail(`forward refused: ${drawn.error.toString()}`); }
	if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
	check(view);
	stage = stage + 1;
	if (stage < FRAMES) { return; }
	console.log("PASS appMaterial textures: each quadrant is the segment's two textures on the CPU");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
