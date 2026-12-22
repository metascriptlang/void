// Soft particles against URP's rule (ShaderLibrary/Particles.hlsl:104-120), with the linear eye
// depths taken from real cameras: the fade, the material's block, the key it draws with, what the
// renderer refuses, and the passes a forward frame records with and without one.

import { Mat4, Vec3, identity } from "../math/math3d";
import { Mat4x4f, Vec4f, mat4x4f, vec3f, vec4f } from "../shader/std";
import { BlendMode, Compare, Face, RenderState } from "../gpu/state";
import { Camera3D, CameraProjection, CameraView, ProjectionKind } from "../void3d/camera";
import { softDepthLine, softParticleFade } from "../void3d/shader3d";
import { SoftParticleError, softParticleBlock } from "../void3d/softParticle";
import { Material, MaterialKind, Phase } from "../void3d/material";
import {
	Program, Preset, ProgramKey, VertexLayout, BILLBOARD_UNIFORM_SLOT, BILLBOARD_UNIFORM_LENGTH,
	SCENE_DEPTH_SCENE_VIEWS, VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH, declares, isScreenProgram,
	textureSlotMask, samplerSlotMask, uniformBlockLength, vertexLayoutOf,
} from "../void3d/gpu3d";
import {
	DrawContext, DrawItem, MaterialId, MeshId, addMaterial, reserveUniforms, writeUniforms,
} from "../void3d/draw";
import {
	Renderer, RendererError, RENDERER_UNIFORM_LENGTH, beginFrame,
} from "../void3d/renderer";
import { ParticleSystemAsset } from "../particles/asset";
import { added, litShape } from "./drawHelpers";
when (voidDummy) {
	import { Vec4 } from "../math/math3d";
	import { DOOR_STAT_PASSES, doorCommit, doorFrameStat, doorSetup, doorShutdown } from "../gpu/doorGpu.ms";
	import { addStreamMesh, writeStream } from "../void3d/draw";
	import { PARTICLE_VISUAL_INSTANCE_STRIDE } from "../void3d/particleWriter";
	import {
		ForwardRenderer, FORWARD_HDR_UNIFORM_LENGTH, FORWARD_OUTLINE_UNIFORM_LENGTH, endPrepared,
		prepareFrame, setOutlineBlend,
	} from "../void3d/forwardRenderer";
}

const EYE: Vec3 = { x: 1.0, y: 3.0, z: 5.0 };

function viewThrough(projection: CameraProjection): CameraView {
	const camera: Camera3D = {
		position: EYE, yaw: 0.3, pitch: 0.4, nearPlane: 0.1, farPlane: 40.0, projection: projection,
	};
	const view = camera.resolve(320, 240);
	if (!view.ok) { unreachable; }
	return view.value;
}

function bothViews(): Vec<CameraView> {
	return [
		viewThrough({ kind: ProjectionKind.Perspective, fovY: 0.9 }),
		viewThrough({ kind: ProjectionKind.Orthographic, worldPerTexel: 0.02, snap: false }),
	];
}

function columnsOf(m: Mat4): Mat4x4f {
	return mat4x4f(
		vec4f(m.m11, m.m12, m.m13, m.m14), vec4f(m.m21, m.m22, m.m23, m.m24),
		vec4f(m.m31, m.m32, m.m33, m.m34), vec4f(m.m41, m.m42, m.m43, m.m44),
	);
}

// The point `deep` in front of the eye along the view axis and `across`, `up` beside it: what a
// linear eye depth measures, whichever way the pixel's ray leans.
function pointAt(view: CameraView, deep: float32, across: float32, up: float32): Vec4f {
	const right: Vec3 = view.basis.right;
	const high: Vec3 = view.basis.up;
	const toward: Vec3 = right.cross(high);
	return vec4f(
		view.eye.x - toward.x * deep + right.x * across + high.x * up,
		view.eye.y - toward.y * deep + right.y * across + high.y * up,
		view.eye.z - toward.z * deep + right.z * across + high.z * up, 1.0,
	);
}

// The fade of a particle `deep` from the eye before a scene `behind` it, both off the view's axis
// and apart across it.
function fadeAt(view: CameraView, deep: float32, behind: float32, near: float32, far: float32): float32 {
	const viewProj: Mat4x4f = columnsOf(view.viewProj);
	const toward: Vec3 = view.basis.right.cross(view.basis.up);
	const line: Vec4f = softDepthLine(
		viewProj, viewProj * pointAt(view, deep, 0.7, -0.4), vec3f(toward.x, toward.y, toward.z),
	);
	const scene: Vec4f = viewProj * pointAt(view, deep + behind, -0.3, 0.2);
	return softParticleFade(line, scene.z / scene.w, near, 1.0 / (far - near));
}

function nearly(actual: float32, expected: float32): boolean {
	return Math.abs(actual - expected) < 0.001;
}

test "the fade is linear in eye depth from near to far, for a perspective and an orthographic camera" {
	for (const view of bothViews()) {
		for (const deep of [1.5, 6.0]) {
			assert nearly(fadeAt(view, deep as float32, 0.25, 0.5, 2.5), 0.0);
			assert nearly(fadeAt(view, deep as float32, 1.0, 0.5, 2.5), 0.25);
			assert nearly(fadeAt(view, deep as float32, 1.5, 0.5, 2.5), 0.5);
			assert nearly(fadeAt(view, deep as float32, 2.5, 0.5, 2.5), 1.0);
			assert fadeAt(view, deep as float32, 9.0, 0.5, 2.5) == 1.0;
		}
		assert nearly(fadeAt(view, 6.0, 0.0, 0.0, 1.0), 0.0);
		assert nearly(fadeAt(view, 6.0, 0.6, 0.0, 1.0), 0.6);
		assert fadeAt(view, 6.0, -0.5, 0.0, 1.0) == 0.0;
	}
}

test "a pixel nothing opaque covers keeps the far plane's depth, and the particle whole" {
	for (const view of bothViews()) {
		const viewProj: Mat4x4f = columnsOf(view.viewProj);
		const toward: Vec3 = view.basis.right.cross(view.basis.up);
		const line: Vec4f = softDepthLine(
			viewProj, viewProj * pointAt(view, 6.0, 0.7, -0.4), vec3f(toward.x, toward.y, toward.z),
		);
		assert softParticleFade(line, 1.0, 0.0, 1.0) == 1.0;
	}
}

test "a soft particle's block is the billboard's with near and one over the fade's length" {
	const asset = ParticleSystemAsset.defaults();
	const block = softParticleBlock(asset.renderer.softParticlesNear, asset.renderer.softParticlesFar);
	if (!block.ok) { unreachable; }
	const expected: Vec<float32> = [1.0, 1.0, 1.0, 1.0, 0.0, 0.0, 0.0, 1.0];
	assert block.value.length == expected.length;
	for (let i = 0; i < expected.length; i++) { assert block.value[i] == expected[i]; }
	const lit = softParticleBlock(0.5, 2.5, { red: 0.25, green: 0.5, blue: 0.75, alpha: 0.5 }, true);
	if (!lit.ok) { unreachable; }
	const tinted: Vec<float32> = [0.25, 0.5, 0.75, 0.5, 0.0, 1.0, 0.5, 0.5];
	for (let i = 0; i < tinted.length; i++) { assert lit.value[i] == tinted[i]; }
}

test "a fade that ends where it starts, starts behind the scene or is not finite is refused" {
	const nan: float32 = Number.NaN as float32;
	const inf: float32 = Number.POSITIVE_INFINITY as float32;
	const ranges: Vec<Vec<float32>> = [[0.0, 0.0], [1.0, 1.0], [2.0, 1.0], [-0.5, 1.0], [0.0, 1.0e-45]];
	for (const range of ranges) {
		const block = softParticleBlock(range[0], range[1]);
		assert !block.ok && block.error == SoftParticleError.FadeRange;
	}
	const wild: Vec<Vec<float32>> = [[nan, 1.0], [0.0, nan], [0.0, inf]];
	for (const range of wild) {
		const block = softParticleBlock(range[0], range[1]);
		assert !block.ok && block.error == SoftParticleError.NonFinite;
	}
	const colour = softParticleBlock(0.0, 1.0, { red: nan, green: 1.0, blue: 1.0, alpha: 1.0 });
	assert !colour.ok && colour.error == SoftParticleError.NonFinite;
}

test "SoftParticle is ParticleVisual with the scene depth bound, in the core preset, never cut out" {
	const hard: ProgramKey = ProgramKey.of(Program.ParticleVisual);
	const soft: ProgramKey = ProgramKey.of(Program.SoftParticle);
	assert (Program.SoftParticle as int32) == 23 && !isScreenProgram(Program.SoftParticle);
	for (const key of [soft, soft.withPremultiplied()]) {
		assert declares(key) && vertexLayoutOf(key) == VertexLayout.ParticleVisual;
		assert !declares({ ...key, preset: Preset.PixelArt }) && !declares({ ...key, preset: Preset.Shadow });
		assert !declares({ ...key, cutout: true });
		assert uniformBlockLength(key, BILLBOARD_UNIFORM_SLOT) == BILLBOARD_UNIFORM_LENGTH;
		assert textureSlotMask(key) == (textureSlotMask(hard) | SCENE_DEPTH_SCENE_VIEWS);
		assert samplerSlotMask(key) == samplerSlotMask(hard);
	}
	assert (textureSlotMask(hard) & SCENE_DEPTH_SCENE_VIEWS) == 0;
	const material: Material = Material.ofKind(Program.SoftParticle, MaterialKind.Alpha);
	assert material.phase == Phase.Alpha && material.pass.culling == Face.None;
	assert !material.pass.depthWrite && material.pass.depthTest != Compare.Always;
}

function softMaterial(context: DrawContext, material: Material): MaterialId {
	const block = reserveUniforms(context, BILLBOARD_UNIFORM_SLOT, BILLBOARD_UNIFORM_LENGTH);
	const values = softParticleBlock(0.0, 1.0);
	if (!block.ok || !values.ok) { unreachable; }
	if (!writeUniforms(context, block.value, values.value).ok) { unreachable; }
	const made = addMaterial(context, { ...material, uniforms: block.value });
	if (!made.ok) { unreachable; }
	return made.value;
}

// The mesh has the wrong layout on purpose: a material the soft rules let through is refused by
// VertexLayout next, before anything needs a device.
function refusalOf(material: Material): RendererError {
	const context: DrawContext =
		DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH + BILLBOARD_UNIFORM_LENGTH);
	const mesh: MeshId = added(context, litShape());
	const core = Renderer.createDrawing(context, Preset.Core);
	if (!core.ok) { unreachable; }
	const items: Vec<DrawItem> =
		[{ mesh: mesh, material: softMaterial(context, material), world: identity() }];
	const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	const began = beginFrame(core.value, items, camera, lights);
	if (began.ok) { unreachable; }
	return began.error;
}

test "a soft material is refused where no scene depth is copied and where its fade would not show" {
	assert refusalOf(Material.ofKind(Program.SoftParticle, MaterialKind.Alpha)) == RendererError.VertexLayout;
	assert refusalOf(Material.ofKind(Program.SoftParticle, MaterialKind.Add)) == RendererError.VertexLayout;
	assert refusalOf(Material.ofKind(Program.SoftParticle, MaterialKind.Opaque)) ==
		RendererError.SoftParticlePhase;
	const alpha: RenderState = RenderState.defaults().withDepth(false, Compare.Less).withBlendMode(BlendMode.Alpha);
	for (const phase of [Phase.BeforeToneMap, Phase.AfterToneMap, Phase.Overlay]) {
		assert refusalOf(Material.plain(Program.SoftParticle, alpha, phase)) == RendererError.SoftParticlePhase;
	}
	assert refusalOf(Material.ofKind(Program.SoftParticle, MaterialKind.SoftAdd)) ==
		RendererError.SoftParticleBlend;
	const premultiplied: Material = Material.keyed(
		ProgramKey.of(Program.SoftParticle).withPremultiplied(), alpha.withBlendMode(BlendMode.AlphaAdd),
		Phase.Alpha,
	);
	assert refusalOf(premultiplied) == RendererError.VertexLayout;
}

when (voidDummy) {
	enum Target { Ldr, Hdr, Outlined }

	const CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };

	// The passes one forward frame records for `live` particles of `program`, drawn by one stream.
	function passesOf(target: Target, program: Program, kind: MaterialKind, live: int32): int64 {
		doorSetup(null, null, 2, 0, 1);
		const context: DrawContext = DrawContext.withUniformCapacity(
			FORWARD_HDR_UNIFORM_LENGTH + FORWARD_OUTLINE_UNIFORM_LENGTH + BILLBOARD_UNIFORM_LENGTH,
		);
		const made = target == Target.Hdr ? ForwardRenderer.createHdrWhere(context, CLEAR, true) :
			ForwardRenderer.create(context, CLEAR);
		if (!made.ok) { unreachable; }
		const renderer: ForwardRenderer = made.value;
		if (target == Target.Outlined) { setOutlineBlend(renderer, 1.0); }
		const stream = addStreamMesh(context, 2, VertexLayout.ParticleVisual);
		if (!stream.ok) { unreachable; }
		const rows: Vec<float32> = new Array(2 * PARTICLE_VISUAL_INSTANCE_STRIDE);
		if (!writeStream(context, stream.value, rows, live).ok) { unreachable; }
		let items: Vec<DrawItem> = [{
			mesh: stream.value, material: softMaterial(context, Material.ofKind(program, kind)), world: identity(),
		}];
		let camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		bothViews()[0].writeCameraBlock(camera);
		const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
		const drawn = prepareFrame(renderer, items, camera, lights, 64, 64);
		if (!drawn.ok) { console.error("prepareFrame: " + drawn.error.toString()); unreachable; }
		endPrepared(renderer);
		doorCommit();
		const passes: int64 = doorFrameStat(DOOR_STAT_PASSES);
		doorShutdown();
		return passes;
	}

	test "a soft particle adds the depth copy and one pass, and a frame that draws none adds neither" {
		for (const kind of [MaterialKind.Alpha, MaterialKind.Add]) {
			for (const target of [Target.Ldr, Target.Hdr]) {
				const hard: int64 = passesOf(target, Program.ParticleVisual, kind, 1);
				assert hard > 0;
				assert passesOf(target, Program.SoftParticle, kind, 1) == hard + 2;
				assert passesOf(target, Program.SoftParticle, kind, 0) == hard;
			}
			const outlined: int64 = passesOf(Target.Outlined, Program.ParticleVisual, kind, 1);
			assert passesOf(Target.Outlined, Program.SoftParticle, kind, 1) == outlined + 1;
		}
	}
}
