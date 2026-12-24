import { Mat4x4f, Vec4f } from "../../shader/std";

export struct MaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
}

// gpu3d.ms MOVING_*: materialParams, then what a key with a UV transform, a back texture, a
// dissolve or a flipbook reads; the emissive blocks add the emissive vec4 (gpu3d.ms emissiveBase).
export struct MovingMaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
	uvMatrix: Vec4f;
	uvMotion: Vec4f;
	backUvMatrix: Vec4f;
	backUvOffset: Vec4f;
	dissolve: Vec4f;
	dissolveEdge: Vec4f;
	flipbookGrid: Vec4f;
	flipbookPlay: Vec4f;
	distanceFade: Vec4f;
	colorKey: Vec4f;
	sinusDeform: Vec4f;
}

// gpu3d.ms PBR_*: materialParams, then metalness, roughness and occlusion in x, y and z, then the
// UV transform every pbr key reads, then a parallax key's step count in x, then the specular tint
// in rgb and the reflectance in w.
export struct PbrMaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
	pbr: Vec4f;
	uvMatrix: Vec4f;
	uvMotion: Vec4f;
	parallax: Vec4f;
	specular: Vec4f;
}

// gpu3d.ms PBR_* then EMISSIVE_*: a pbr key that emits holds the emissive vec4 after the pbr one.
export struct PbrEmissiveMaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
	pbr: Vec4f;
	uvMatrix: Vec4f;
	uvMotion: Vec4f;
	parallax: Vec4f;
	specular: Vec4f;
	emissive: Vec4f;
}

// gpu3d.ms LOD_BIAS_*: a mip-bias key's block, the plain one and then the bias.
export struct LodBiasMaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
	lodBias: Vec4f;
}

// gpu3d.ms FORWARD_SPECULAR_*: a forward-specular key's block, the plain one and then the specular.
export struct ForwardSpecularMaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
	specular: Vec4f;
}

// gpu3d.ms COLOR_TRANSFORM_*: a colour-transform key's own block, then the transform's floats.
export struct ColorTransformMaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
	colorMatrix: Mat4x4f;
	colorAdd: Vec4f;
}

export struct PbrColorTransformMaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
	pbr: Vec4f;
	uvMatrix: Vec4f;
	uvMotion: Vec4f;
	parallax: Vec4f;
	specular: Vec4f;
	colorMatrix: Mat4x4f;
	colorAdd: Vec4f;
}

export struct EmissiveMaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
	emissive: Vec4f;
}

export struct MovingEmissiveMaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
	uvMatrix: Vec4f;
	uvMotion: Vec4f;
	backUvMatrix: Vec4f;
	backUvOffset: Vec4f;
	dissolve: Vec4f;
	dissolveEdge: Vec4f;
	flipbookGrid: Vec4f;
	flipbookPlay: Vec4f;
	distanceFade: Vec4f;
	colorKey: Vec4f;
	sinusDeform: Vec4f;
	emissive: Vec4f;
}

export struct UnlitMaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
}

export struct MovingUnlitMaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
	uvMatrix: Vec4f;
	uvMotion: Vec4f;
	backUvMatrix: Vec4f;
	backUvOffset: Vec4f;
	dissolve: Vec4f;
	dissolveEdge: Vec4f;
	flipbookGrid: Vec4f;
	flipbookPlay: Vec4f;
	distanceFade: Vec4f;
	colorKey: Vec4f;
	sinusDeform: Vec4f;
}
