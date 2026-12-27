import { Vec4 } from "../../math/math3d";
import { PixelFormat } from "../../gpu/door";
import {
	RenderTarget,
	ColorAttachment,
	DepthAttachment,
	TargetLayout,
	Sampler,
} from "../../gpu/target";
import { stop } from "../stop";
import { MaterialId } from "../draw";
import { ScaledCopy } from "../screenFx";
import { SkyPass } from "../sky";
import { FxaaPass } from "../fxaa";
import { FrameReflections } from "../reflectionHook";
import { AMBIENT_OCCLUSION_UNIFORM_LENGTH, AmbientOcclusion } from "../ambientOcclusion";
import { EffectStep, FrameColours, ScreenEffect, isOwnPass } from "../screenEffect";
import {
	ForwardOutlineSettings,
	ForwardOutlinePass,
	FORWARD_OUTLINE_PASS_UNIFORM_LENGTH,
} from "../forwardOutline";
import { ToneMapPass, TONE_MAP_PASS_UNIFORM_LENGTH } from "../toneMap";
import { Renderer, RendererError, RENDERER_UNIFORM_LENGTH, sceneDepthFormat } from "../renderer";
import { SceneDepth } from "../../particles/sceneDepth";
import { DepthCopy } from "../shadowCopy";
import { DepthFirst } from "../depthFirst";
import { BufferId } from "../../gpu/handles";

export interface ForwardRenderer {
	core: Renderer;
	background: Vec4;
	colorTarget: RenderTarget;
	depthTarget: RenderTarget;
	sampler: Sampler;
	// What a scaled copy to the screen reads its target through with a linear filter.
	linearSampler: Sampler;
	scaledCopy: ScaledCopy;
	sky: SkyPass;
	sceneColors: Vec<ColorAttachment>;
	sceneDepth: DepthAttachment;
	// The scene depth the stored pass left, loaded for the tone-map phases, which test it.
	toneDepth: DepthAttachment;
	// The same, loaded for the Alpha and Additive lists of a frame with soft particles.
	blendedDepth: DepthAttachment;
	copyMaterial: MaterialId;
	overMaterial: MaterialId;
	outlineBlend: float32;
	outlineSettings: ForwardOutlineSettings;
	outline: ForwardOutlinePass | null;
	// The opaque scene's depth as a frame's soft particles read it; allocated by the first of them.
	softDepth: RenderTarget;
	softDepthCopy: DepthCopy;
	// Whether depthSeen was asked for what `seen` holds, the last frame's depth.
	keepsSeen: boolean;
	seen: SceneDepth;
	// An HDR preset's target and tone map; null for an LDR one.
	toneMap: ToneMapPass | null;
	hdrColors: Vec<ColorAttachment>;
	// FXAA when setFxaa turned it on, the frame's last pass.
	fxaa: FxaaPass | null;
	// The ambient occlusion setScalableAo turned on, drawn before the scene.
	ambientOcclusion: AmbientOcclusion | null;
	// The opaque depth setOcclusionCulling turned on, drawn before the scene pass loads it.
	depthFirst: DepthFirst | null;
	// What setSsr (ssr.ms) turned on, drawn over the lit colour after the decals.
	reflections: FrameReflections | null;
	effects: Vec<ScreenEffect>;
	// The encoded colour and, in an HDR preset, the lit one, as the passes after the scene hand
	// them on. `spare` and `hdrSpare` are their second targets, allocated with the first pass that
	// needs one.
	shown: FrameColours;
	hdr: FrameColours;
	spare: RenderTarget;
	hdrSpare: RenderTarget;
	// How many times the colour and depth targets were made: the first prepare, a new size or a
	// new GPU context each add one. A caller holding the target's view (a void2d tile of
	// `colorTarget`) renews it when this differs from the value it saw, in place of a poll of
	// the image id (Heaps' `Texture.onContextLost`, which a resize does not fire).
	targetEpoch: int32;
	closed: boolean;
}

export enum ForwardError {
	UniformPoolFull,
	CameraBlockLength,
	LightBlockLength,
	ProgramNotDrawn,
	AppMaterialRow,
	MaterialBlock,
	VertexLayout,
	MaterialTexture,
	QuadMesh,
	UniformsReplaced,
	TextureReplaced,
	StaleMesh,
	StaleMaterial,
	ForeignMesh,
	ForeignMaterial,
	ProgramNotCast,
	CasterBlock,
	SkinPose,
	Instances,
	DrawRange,
	MeshLod,
	CameraPosition,
	MeshWrite,
	// RendererError.BadShadowSpot and SpotShadowUnattached, and their cube counterparts.
	BadShadowSpot,
	SpotShadowUnattached,
	BadCubeShadow,
	CubeShadowUnattached,
	// RendererError.BadCookieSpot and StaleCookie.
	BadCookieSpot,
	StaleCookie,
	TargetSize,
	// The device cannot render into an Rgba16f target (GLES3 and WebGL2 without a
	// color-buffer-float extension); there is no LDR fallback.
	HdrUnsupported,
	OutlineBlendedOpaque,
	OutlineOpaqueDepth,
	OutlineTranslucentDepthWrite,
	// RendererError.ClusterViewUnset, ClusterViewStale, ClusterAssign and ClusterUpload.
	ClusterViewUnset,
	ClusterViewStale,
	ClusterAssign,
	ClusterUpload,
	// The view set with setCameraView was resolved for another size than the scene target.
	ClusterViewSize,
	// setSky shows a sky and no environment is attached to draw it from.
	SkyWithoutEnvironment,
	// RendererError.StencilTarget, SoftParticlePhase and SoftParticleBlend.
	StencilTarget,
	SoftParticlePhase,
	SoftParticleBlend,
}

// Floats of the uniform pool the preset needs: the core's blocks, and nothing of its own.
export const FORWARD_UNIFORM_LENGTH: int32 = RENDERER_UNIFORM_LENGTH;
// Budget for plain create plus its lazily reserved outline passes.
export const FORWARD_OUTLINE_UNIFORM_LENGTH: int32 =
	FORWARD_UNIFORM_LENGTH + FORWARD_OUTLINE_PASS_UNIFORM_LENGTH;

// An HDR preset's floats: the core's blocks and the tone map's.
export const FORWARD_HDR_UNIFORM_LENGTH: int32 =
	RENDERER_UNIFORM_LENGTH + TONE_MAP_PASS_UNIFORM_LENGTH;

// The scene pass's attachments: the target half of its pipeline keys.
export const FORWARD_LAYOUT: TargetLayout = {
	color0: PixelFormat.Rgba8,
	color1: PixelFormat.None,
	color2: PixelFormat.None,
	color3: PixelFormat.None,
	depth: PixelFormat.Depth,
	sampleCount: 1,
};

// An HDR preset's scene pass.
export const FORWARD_HDR_LAYOUT: TargetLayout = { ...FORWARD_LAYOUT, color0: PixelFormat.Rgba16f };

export const FAR_DEPTH: float32 = 1.0;
export const SCREEN_CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };

// The scene pass's layout with the depth this renderer allocates.
export function sceneLayout(this renderer: ForwardRenderer): TargetLayout {
	const layout: TargetLayout = renderer.toneMap !== null ? FORWARD_HDR_LAYOUT : FORWARD_LAYOUT;
	return {
		...layout, depth: sceneDepthFormat(renderer.core.depthStencil),
		reversedDepth: renderer.core.reversedDepth,
	};
}

export function fromCore(error: RendererError): ForwardError {
	return match (error) {
		RendererError.UniformPoolFull => ForwardError.UniformPoolFull,
		RendererError.CameraBlockLength => ForwardError.CameraBlockLength,
		RendererError.LightBlockLength => ForwardError.LightBlockLength,
		RendererError.ProgramNotDrawn => ForwardError.ProgramNotDrawn,
		RendererError.AppMaterialRow => ForwardError.AppMaterialRow,
		RendererError.MaterialBlock => ForwardError.MaterialBlock,
		RendererError.VertexLayout => ForwardError.VertexLayout,
		RendererError.MaterialTexture => ForwardError.MaterialTexture,
		RendererError.QuadMesh => ForwardError.QuadMesh,
		RendererError.UniformsReplaced => ForwardError.UniformsReplaced,
		RendererError.TextureReplaced => ForwardError.TextureReplaced,
		RendererError.StaleMesh => ForwardError.StaleMesh,
		RendererError.StaleMaterial => ForwardError.StaleMaterial,
		RendererError.ForeignMesh => ForwardError.ForeignMesh,
		RendererError.ForeignMaterial => ForwardError.ForeignMaterial,
		RendererError.ProgramNotCast => ForwardError.ProgramNotCast,
		RendererError.CasterBlock => ForwardError.CasterBlock,
		RendererError.SkinPose => ForwardError.SkinPose,
		RendererError.Instances => ForwardError.Instances,
		RendererError.DrawRange => ForwardError.DrawRange,
		RendererError.MeshLod => ForwardError.MeshLod,
		RendererError.CameraPosition => ForwardError.CameraPosition,
		RendererError.MeshWrite => ForwardError.MeshWrite,
		RendererError.ShapedLightPreset => { unreachable; },
		RendererError.DecalPreset => { unreachable; },
		RendererError.TonePhasePreset => { unreachable; },
		RendererError.BadShadowSpot => ForwardError.BadShadowSpot,
		RendererError.SpotShadowUnattached => ForwardError.SpotShadowUnattached,
		RendererError.BadCubeShadow => ForwardError.BadCubeShadow,
		RendererError.CubeShadowUnattached => ForwardError.CubeShadowUnattached,
		RendererError.BadCookieSpot => ForwardError.BadCookieSpot,
		RendererError.StaleCookie => ForwardError.StaleCookie,
		RendererError.ClusterViewUnset => ForwardError.ClusterViewUnset,
		RendererError.ClusterViewStale => ForwardError.ClusterViewStale,
		RendererError.ClusterAssign => ForwardError.ClusterAssign,
		RendererError.ClusterUpload => ForwardError.ClusterUpload,
		RendererError.StencilTarget => ForwardError.StencilTarget,
		RendererError.SoftParticlePhase => ForwardError.SoftParticlePhase,
		RendererError.SoftParticleBlend => ForwardError.SoftParticleBlend,
	};
}

export function effectsAt(this renderer: ForwardRenderer, step: EffectStep): int32 {
	let count: int32 = 0;
	for (const effect of renderer.effects) { if (effect.step == step && !effect.isOwnPass()) { count++; } }
	return count;
}

// The passes that hand the encoded colour on, each to the other of its two targets.
export function shownPasses(this renderer: ForwardRenderer, outlined: boolean): int32 {
	const own: int32 = (renderer.fxaa === null ? 0 : 1) + (outlined ? 1 : 0);
	const before: int32 =
		renderer.toneMap === null ? renderer.effectsAt(EffectStep.BeforeToneMap) : 0;
	return own + before + renderer.effectsAt(EffectStep.AfterToneMap);
}

// The colour the BeforeToneMap step is drawn over.
export function litColours(this renderer: ForwardRenderer): FrameColours {
	return renderer.toneMap === null ? renderer.shown : renderer.hdr;
}

export function screenTriangle(renderer: ForwardRenderer): BufferId {
	const core: Renderer = renderer.core;
	return core.context.meshes[core.screenMesh.index].vertexBuffer;
}

export function isClosed(this renderer: ForwardRenderer): boolean {
	return renderer.closed;
}

export function stopOnClosed(call: string): void {
	stop(`${call} on a forward preset that was closed`);
}
