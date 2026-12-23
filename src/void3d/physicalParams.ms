import { Vec4f } from "../shader/std";

// physicalShader.ms's own block, after the vertex, light, frame, shadow and skin blocks.
export const PHYSICAL_UNIFORM_SLOT: int32 = 4;
export const PHYSICAL_PARAMS_LENGTH: int32 = 120;

// Colours are linear. `rolesN` name the map each role reads, 0 for none and 1 to 7 for a map, in
// MapRole order (gltfPhysical.ms); `uvMatrixN` and `uvOffsetN` are map N's KHR_texture_transform,
// with its uv set in uvOffsetN.z. A member's
// name is global to a GLSL stage, hence the prefix.
export struct PhysicalParams {
	// The factor times the vertex colour and the texel; alpha.
	physBase: Vec4f;
	// Metalness, roughness, occlusion strength, alpha cutoff.
	physSurface: Vec4f;
	// The emitted colour times its strength; the normal map's scale.
	physEmissive: Vec4f;
	// The specular colour; the specular factor.
	physSpecular: Vec4f;
	// Clearcoat, its roughness, its normal map's scale; the index of refraction.
	physCoat: Vec4f;
	// The sheen's colour; its roughness.
	physSheen: Vec4f;
	// Iridescence, its index of refraction, its thinnest and thickest layer in nanometres.
	physFilm: Vec4f;
	// Transmission, thickness, dispersion, one over the attenuation distance (0 for no
	// attenuation).
	physGlass: Vec4f;
	// The attenuation's colour; retroreflectivity.
	physAttenuation: Vec4f;
	// The anisotropy's direction times its strength; diffuse transmission; faceOf's flags.
	physGrain: Vec4f;
	// The diffuse transmission's colour.
	physThrough: Vec4f;
	roles0: Vec4f;
	roles1: Vec4f;
	roles2: Vec4f;
	roles3: Vec4f;
	roles4: Vec4f;
	uvMatrix1: Vec4f;
	uvOffset1: Vec4f;
	uvMatrix2: Vec4f;
	uvOffset2: Vec4f;
	uvMatrix3: Vec4f;
	uvOffset3: Vec4f;
	uvMatrix4: Vec4f;
	uvOffset4: Vec4f;
	uvMatrix5: Vec4f;
	uvOffset5: Vec4f;
	uvMatrix6: Vec4f;
	uvOffset6: Vec4f;
	uvMatrix7: Vec4f;
	uvOffset7: Vec4f;
}
