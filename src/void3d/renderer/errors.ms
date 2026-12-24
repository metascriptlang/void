import { ProgramError } from "../gpu3d";
import { DrawContext, MeshId, MaterialId, issuedMaterial, issuedMesh } from "../draw";

export enum RendererError {
	UniformPoolFull,
	CameraBlockLength,
	LightBlockLength,
	ProgramNotDrawn,
	// The material's appMaterial family names no program row for the key it is drawn with here.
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
	// The pixel-art preset's toon lights are points: a spot, rectangle or capsule slot has no
	// toon term there, and drawing it as a point would light the wrong place.
	ShapedLightPreset,
	// The pixel-art preset has no decal pass, so a Decal-phase item would not be drawn.
	DecalPreset,
	// The pixel-art preset draws none of the tone-map phases (BeforeToneMap, AfterToneMap,
	// Overlay).
	TonePhasePreset,
	// The light block's spot caster is no spot record of it, or makes no camera
	// (lightShape.ms perspectiveCamera).
	BadShadowSpot,
	// The light block names a spot caster and no spot map is attached (attachSpotShadow).
	SpotShadowUnattached,
	// The light block's cube caster is no point, rectangle or capsule record of it, or its range
	// does not reach past its near plane (cubeShadow.ms).
	BadCubeShadow,
	// The light block names a cube caster and no cube map is attached (attachCubeShadow).
	CubeShadowUnattached,
	// The frame has a positioned light and no view to cluster it in (setCameraView).
	ClusterViewUnset,
	// The camera block is not the view's viewProj: the lights would be clustered in another view.
	ClusterViewStale,
	// clusters.ms refused the view or a light (a zero-sized target, a light out of range).
	ClusterAssign,
	ClusterUpload,
	// The light block's cookie spot is no spot record of it, or makes no camera.
	BadCookieSpot,
	// The cookie spot's texture is not a live one of this context: released, or another's.
	StaleCookie,
	// A material's pass has a stencil and the scene depth has no stencil bits (depthStencil).
	StencilTarget,
	// A SoftParticle material outside Alpha and Additive, the lists drawn over a copy of the scene
	// depth.
	SoftParticlePhase,
	// A SoftParticle material whose blend does not weigh the colour by its alpha (SoftAdd), so the
	// fade would not show.
	SoftParticleBlend,
}

export function meshError(context: DrawContext, id: MeshId): RendererError {
	return context.issuedMesh(id) ? RendererError.StaleMesh : RendererError.ForeignMesh;
}

export function materialError(context: DrawContext, id: MaterialId): RendererError {
	return context.issuedMaterial(id) ? RendererError.StaleMaterial : RendererError.ForeignMaterial;
}

export function castError(error: ProgramError): RendererError {
	return match (error) {
		ProgramError.NotDrawn => RendererError.ProgramNotCast,
		ProgramError.BlockShort => RendererError.CasterBlock,
		ProgramError.AppMaterialRow => RendererError.AppMaterialRow,
	};
}
