import { Vec4 } from "../../math/math3d";
import { PixelFormat, LoadAction } from "../../gpu/door";
import { stop } from "../stop";
import { UniformBlock } from "../material";
import {
	RenderTarget,
	ColorAttachment,
	DepthAttachment,
	TargetLayout,
	Sampler,
} from "../../gpu/target";
import { MaterialId } from "../draw";
import { LowResView } from "../blit";
import { PaletteLut } from "../palette";
import { ToneMapPass, TONE_MAP_PASS_UNIFORM_LENGTH, linearBackground } from "../toneMap";
import { Renderer, RendererError, RENDERER_UNIFORM_LENGTH, sceneDepthFormat } from "../renderer";
import { Stage, PixelArtSettings } from "./settings";
import { PixelArtLook } from "./look";

export const POST_UNIFORM_SLOT: int32 = 0;
export const POST_UNIFORM_LENGTH: int32 = 20;
export const BLIT_UNIFORM_SLOT: int32 = 0;
export const BLIT_UNIFORM_LENGTH: int32 = 8;

export enum PixelArtError {
	UniformPoolFull,
	PaletteLevels,
	CameraBlockLength,
	LightBlockLength,
	ScreenBlockLength,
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
	ShapedLight,
	// RendererError.DecalPreset.
	Decal,
	// RendererError.TonePhasePreset.
	TonePhase,
	RampLevels,
	BlendedOpaque,
	TranslucentDepthWrite,
	// As ForwardError.HdrUnsupported.
	HdrUnsupported,
	FogRange,
	// RendererError.ClusterViewUnset, ClusterViewStale, ClusterAssign and ClusterUpload.
	ClusterViewUnset,
	ClusterViewStale,
	ClusterAssign,
	ClusterUpload,
	// The view set with setCameraView was resolved for another size than the scene target.
	ClusterViewSize,
	// As ForwardError.StencilTarget.
	StencilTarget,
}

export interface PixelArtRenderer {
	core: Renderer;
	settings: PixelArtSettings;
	look: PixelArtLook;
	stages: Vec<Stage>;
	colorTarget: RenderTarget;
	normalTarget: RenderTarget;
	coverageTarget: RenderTarget;
	depthTarget: RenderTarget;
	postTarget: RenderTarget;
	overTarget: RenderTarget;
	sampler: Sampler;
	palette: PaletteLut;
	sceneColors: Vec<ColorAttachment>;
	sceneDepth: DepthAttachment;
	translucentColors: Vec<ColorAttachment>;
	translucentDepth: DepthAttachment;
	postColors: Vec<ColorAttachment>;
	// An HDR preset's scene target and tone map, which writes `colorTarget`; null for an LDR one.
	toneMap: ToneMapPass | null;
	toneMapColors: Vec<ColorAttachment>;
	// As ForwardRenderer.targetEpoch, for the four targets.
	targetEpoch: int32;
	postBlock: UniformBlock;
	blitBlock: UniformBlock;
	overBlock: UniformBlock;
	postValues: Vec<float32>;
	blitValues: Vec<float32>;
	postMaterial: MaterialId;
	blitMaterial: MaterialId;
	overMaterial: MaterialId;
	// The view the last frame drew.
	view: LowResView;
	closed: boolean;
}

// Floats of the uniform pool the preset needs, the core's blocks included.
export const PIXEL_ART_UNIFORM_LENGTH: int32 =
	RENDERER_UNIFORM_LENGTH + POST_UNIFORM_LENGTH + 2 * BLIT_UNIFORM_LENGTH;

// An HDR preset's floats: the same and the tone map's block.
export const PIXEL_ART_HDR_UNIFORM_LENGTH: int32 =
	PIXEL_ART_UNIFORM_LENGTH + TONE_MAP_PASS_UNIFORM_LENGTH;

// Attachment formats of the scene and post passes: the target half of their pipeline keys.
export const SCENE_LAYOUT: TargetLayout = {
	color0: PixelFormat.Rgba8,
	color1: PixelFormat.Rgba8,
	color2: PixelFormat.Rgba8,
	color3: PixelFormat.None,
	depth: PixelFormat.Depth,
	sampleCount: 1,
};

export const TRANSLUCENT_LAYOUT: TargetLayout = {
	color0: PixelFormat.Rgba8,
	color1: PixelFormat.None,
	color2: PixelFormat.None,
	color3: PixelFormat.None,
	depth: PixelFormat.Depth,
	sampleCount: 1,
};

// An HDR preset's scene and translucent passes.
export const HDR_SCENE_LAYOUT: TargetLayout = { ...SCENE_LAYOUT, color0: PixelFormat.Rgba16f };
export const HDR_TRANSLUCENT_LAYOUT: TargetLayout =
	{ ...TRANSLUCENT_LAYOUT, color0: PixelFormat.Rgba16f };

export const POST_LAYOUT: TargetLayout = {
	color0: PixelFormat.Rgba8,
	color1: PixelFormat.Rgba8,
	color2: PixelFormat.None,
	color3: PixelFormat.None,
	depth: PixelFormat.None,
	sampleCount: 1,
};

// The scene or translucent pass's layout with the depth this renderer allocates.
export function sceneLayout(this renderer: PixelArtRenderer, translucent: boolean): TargetLayout {
	const hdr: boolean = renderer.toneMap !== null;
	const layout: TargetLayout = translucent ?
		(hdr ? HDR_TRANSLUCENT_LAYOUT : TRANSLUCENT_LAYOUT) :
		(hdr ? HDR_SCENE_LAYOUT : SCENE_LAYOUT);
	return { ...layout, depth: sceneDepthFormat(renderer.core.depthStencil) };
}

// The target the scene passes draw into: the HDR target when there is one, cleared to the
// background decoded, else the colour target.
export function sceneColor(
	this renderer: PixelArtRenderer,
	load: LoadAction,
	clear: Vec4,
): ColorAttachment {
	const toneMap: ToneMapPass | null = renderer.toneMap;
	if (toneMap === null) { return renderer.colorTarget.asColor(load, clear); }
	return toneMap.target.asColor(load, linearBackground(clear));
}

export function fromCore(error: RendererError): PixelArtError {
	return match (error) {
		RendererError.UniformPoolFull => PixelArtError.UniformPoolFull,
		RendererError.CameraBlockLength => PixelArtError.CameraBlockLength,
		RendererError.LightBlockLength => PixelArtError.LightBlockLength,
		RendererError.ProgramNotDrawn => PixelArtError.ProgramNotDrawn,
		RendererError.AppMaterialRow => PixelArtError.AppMaterialRow,
		RendererError.MaterialBlock => PixelArtError.MaterialBlock,
		RendererError.VertexLayout => PixelArtError.VertexLayout,
		RendererError.MaterialTexture => PixelArtError.MaterialTexture,
		RendererError.QuadMesh => PixelArtError.QuadMesh,
		RendererError.UniformsReplaced => PixelArtError.UniformsReplaced,
		RendererError.TextureReplaced => PixelArtError.TextureReplaced,
		RendererError.StaleMesh => PixelArtError.StaleMesh,
		RendererError.StaleMaterial => PixelArtError.StaleMaterial,
		RendererError.ForeignMesh => PixelArtError.ForeignMesh,
		RendererError.ForeignMaterial => PixelArtError.ForeignMaterial,
		RendererError.ProgramNotCast => PixelArtError.ProgramNotCast,
		RendererError.CasterBlock => PixelArtError.CasterBlock,
		RendererError.SkinPose => PixelArtError.SkinPose,
		RendererError.Instances => PixelArtError.Instances,
		RendererError.DrawRange => PixelArtError.DrawRange,
		RendererError.MeshLod => PixelArtError.MeshLod,
		RendererError.CameraPosition => PixelArtError.CameraPosition,
		RendererError.MeshWrite => PixelArtError.MeshWrite,
		RendererError.DecalPreset => PixelArtError.Decal,
		RendererError.TonePhasePreset => PixelArtError.TonePhase,
		RendererError.ShapedLightPreset | RendererError.BadShadowSpot |
			RendererError.SpotShadowUnattached | RendererError.BadCubeShadow |
			RendererError.CubeShadowUnattached | RendererError.BadCookieSpot |
			RendererError.StaleCookie => PixelArtError.ShapedLight,
		RendererError.ClusterViewUnset => PixelArtError.ClusterViewUnset,
		RendererError.ClusterViewStale => PixelArtError.ClusterViewStale,
		RendererError.ClusterAssign => PixelArtError.ClusterAssign,
		RendererError.ClusterUpload => PixelArtError.ClusterUpload,
		RendererError.StencilTarget => PixelArtError.StencilTarget,
		RendererError.SoftParticlePhase | RendererError.SoftParticleBlend => { unreachable; },
	};
}

export function isClosed(this renderer: PixelArtRenderer): boolean {
	return renderer.closed;
}

export function stopOnClosed(call: string): void {
	stop(`${call} on a pixel-art preset that was closed`);
}
