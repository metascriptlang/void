import { Vec4, identity } from "../math/math3d";
import { RenderState, Stencil, StencilOp, Compare } from "../gpu/state";
import { PixelFormat } from "../gpu/door";
import {
	Program, VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH, MATERIAL_UNIFORM_SLOT,
	MATERIAL_UNIFORM_LENGTH,
} from "../void3d/gpu3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MaterialError, addMaterial, reserveUniforms,
} from "../void3d/draw";
import { Material, Phase, UniformBlock } from "../void3d/material";
import { UniformError } from "../void3d/uniformPool";
import { added, litShape } from "./drawHelpers";
import {
	Renderer, RendererError, RENDERER_UNIFORM_LENGTH, beginFrame,
} from "../void3d/renderer";
import {
	ForwardRenderer, ForwardError, FORWARD_OUTLINE_UNIFORM_LENGTH, prepareFrame, setOutlineBlend,
	sceneLayout,
} from "../void3d/forwardRenderer";
import {
	PixelArtRenderer, PixelArtLook, PixelArtSettings, DepthSource, PIXEL_ART_UNIFORM_LENGTH,
	PixelArtError, sceneLayout as pixelArtSceneLayout, prepareFrame as preparePixelArt,
} from "../void3d/pixelArtRenderer";
import { LowResView, ViewError, lowResView } from "../void3d/blit";
import { casterState } from "../void3d/dirShadowMap";

const CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };

function look(): PixelArtLook {
	return {
		background: CLEAR,
		outline: { depthThreshold: 0.006, normalThreshold: 0.6, depthShade: 0.55, normalShade: 1.35 },
		fog: { start: 0.5, end: 0.8, strength: 0.85, color: CLEAR },
		saturation: 0.0,
	};
}

function writing(): Stencil {
	return Stencil.defaults()
		.withOps(StencilOp.Keep, StencilOp.Keep, StencilOp.Replace)
		.withReference(1);
}

function testing(): Stencil {
	return Stencil.defaults().withFunc(Compare.Equal, 0xff, 0x00).withReference(1);
}

function litMaterial(context: DrawContext, pass: RenderState, phase: Phase): MaterialId {
	const block: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
	if (!block.ok) { unreachable; }
	const made: Result<MaterialId, MaterialError> = addMaterial(context, {
		...Material.plain(Program.Lit, pass, phase), uniforms: block.value,
	});
	if (!made.ok) { unreachable; }
	return made.value;
}

function stencilled(context: DrawContext, stencil: Stencil, phase: Phase): MaterialId {
	return litMaterial(context, RenderState.defaults().withStencil(stencil), phase);
}

function itemOf(mesh: MeshId, material: MaterialId): DrawItem {
	return { mesh: mesh, material: material, world: identity() };
}

function coreOf(context: DrawContext, depthStencil: boolean): Renderer {
	const made: Result<Renderer, RendererError> = Renderer.create(context);
	if (!made.ok) { unreachable; }
	made.value.depthStencil = depthStencil;
	return made.value;
}

function coreRefusal(stencil: Stencil, depthStencil: boolean): RendererError | null {
	const context: DrawContext =
		DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH);
	const mesh: MeshId = added(context, litShape());
	const core: Renderer = coreOf(context, depthStencil);
	const items: Vec<DrawItem> = [itemOf(mesh, stencilled(context, stencil, Phase.Opaque))];
	let camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH - 1);
	camera[0] = 7.0;
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	const began: Result<boolean, RendererError> = beginFrame(core, items, camera, lights);
	if (context.uniforms.values[core.cameraBlock.offset] != 0.0 || core.generation != 0) {
		unreachable;
	}
	return began.ok ? null : began.error;
}

test "a stencilled material is refused by a renderer whose scene depth has no stencil bits" {
	for (const stencil of [writing(), testing()]) {
		assert coreRefusal(stencil, false) == RendererError.StencilTarget;
		assert coreRefusal(stencil, true) == RendererError.CameraBlockLength;
	}
}

test "a stencilled decal is refused: its pass samples the DepthStencil scene depth" {
	const context: DrawContext =
		DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH);
	const mesh: MeshId = added(context, litShape());
	const core: Renderer = coreOf(context, true);
	const decal: MaterialId =
		litMaterial(context, RenderState.defaults().withDepth(false, Compare.Always), Phase.Decal);
	const items: Vec<DrawItem> = [itemOf(mesh, decal)];
	const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH - 1);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	const began: Result<boolean, RendererError> = beginFrame(core, items, camera, lights);
	assert !began.ok && began.error == RendererError.StencilDepthSampled;
	core.depthStencil = false;
	const control: Result<boolean, RendererError> = beginFrame(core, items, camera, lights);
	assert !control.ok && control.error == RendererError.CameraBlockLength;
}

test "the forward option allocates a DepthStencil scene depth and keys its passes on it" {
	const context: DrawContext =
		DrawContext.withUniformCapacity(2 * FORWARD_OUTLINE_UNIFORM_LENGTH);
	const plain = ForwardRenderer.create(context, CLEAR);
	const stencil = ForwardRenderer.create(context, CLEAR, true);
	if (!plain.ok || !stencil.ok) { unreachable; }
	assert plain.value.depthTarget.format == PixelFormat.Depth && !plain.value.core.depthStencil;
	assert plain.value.sceneLayout().depth == PixelFormat.Depth;
	assert stencil.value.depthTarget.format == PixelFormat.DepthStencil;
	assert stencil.value.core.depthStencil;
	assert stencil.value.sceneLayout().depth == PixelFormat.DepthStencil;
}

function forwardRefusal(stencil: boolean, outlined: boolean): ForwardError | null {
	const context: DrawContext = DrawContext.withUniformCapacity(
		FORWARD_OUTLINE_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH,
	);
	const mesh: MeshId = added(context, litShape());
	const made = ForwardRenderer.create(context, CLEAR, stencil);
	if (!made.ok) { unreachable; }
	const renderer: ForwardRenderer = made.value;
	if (outlined) { setOutlineBlend(renderer, 1.0); }
	let items: Vec<DrawItem> = [itemOf(mesh, stencilled(context, writing(), Phase.Opaque))];
	const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH - 1);
	const result = prepareFrame(renderer, items, camera, lights, 64, 64);
	if (renderer.colorTarget.image != 0 || renderer.core.generation != 0) { unreachable; }
	return result.ok ? null : result.error;
}

test "a forward frame refuses a stencilled material without the option, and an outline with it" {
	assert forwardRefusal(false, false) == ForwardError.StencilTarget;
	assert forwardRefusal(true, false) == ForwardError.LightBlockLength;
	assert forwardRefusal(true, true) == ForwardError.StencilDepthSampled;
}

test "the pixel-art option keys both scene passes on DepthStencil and refuses a sampled depth" {
	const context: DrawContext = DrawContext.withUniformCapacity(2 * PIXEL_ART_UNIFORM_LENGTH);
	const settings: PixelArtSettings = PixelArtSettings.full();
	const plain = PixelArtRenderer.create(context, settings, look());
	const stencil = PixelArtRenderer.create(context, settings, look(), true);
	if (!plain.ok || !stencil.ok) { unreachable; }
	assert plain.value.depthTarget.format == PixelFormat.Depth;
	assert plain.value.pixelArtSceneLayout(false).depth == PixelFormat.Depth;
	assert stencil.value.depthTarget.format == PixelFormat.DepthStencil;
	assert stencil.value.pixelArtSceneLayout(false).depth == PixelFormat.DepthStencil;
	assert stencil.value.pixelArtSceneLayout(true).depth == PixelFormat.DepthStencil;
	assert settings.depthSource == DepthSource.NormalAlpha;
}

function pixelArtRefusal(stencil: boolean, depthSource: DepthSource): PixelArtError | null {
	const context: DrawContext = DrawContext.withUniformCapacity(PIXEL_ART_UNIFORM_LENGTH);
	const settings: PixelArtSettings = { ...PixelArtSettings.full(), depthSource: depthSource };
	const made = PixelArtRenderer.create(context, settings, look(), stencil);
	if (!made.ok) { unreachable; }
	let items: Vec<DrawItem> = [];
	const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH - 1);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	const view: Result<LowResView, ViewError> = lowResView(1080, 2400, 360, 1, 0);
	if (!view.ok) { unreachable; }
	const result = preparePixelArt(made.value, items, camera, lights, view.value);
	return result.ok ? null : result.error;
}

test "a pixel-art frame refuses a DepthStencil scene depth its post pass samples" {
	assert pixelArtRefusal(true, DepthSource.DepthTexture) == PixelArtError.StencilDepthSampled;
	assert pixelArtRefusal(true, DepthSource.NormalAlpha) == PixelArtError.CameraBlockLength;
	assert pixelArtRefusal(false, DepthSource.DepthTexture) == PixelArtError.CameraBlockLength;
}

test "a shadow caster draws without its material's stencil" {
	for (const stencil of [writing(), testing()]) {
		const material: Material = Material.plain(
			Program.Lit, RenderState.defaults().withStencil(stencil), Phase.Opaque,
		);
		assert material.pass.stencil !== null && material.casterState().stencil === null;
	}
}
