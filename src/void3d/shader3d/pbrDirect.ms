import { Vec3f, Vec4f, clamp, dot, exp2, max, mix, normalize, vec3f } from "../../shader/std";

// Bevy's calculate_F0_dielectric (pbr_functions.wesl:278-280) over its reflectance uniform, the
// specular tint times the reflectance (pbr_material.rs:1221): 0.04 at white and 0.5.
export function dielectricF0(specular: Vec4f): Vec3f {
	const reflectance = specular.rgb * specular.w;
	return reflectance * reflectance * 0.16;
}

// h3d.shader.pbr.Direct (Lighting.hx:125-145) for one light, in linear light: Cook-Torrance GGX
// with Schlick-GGX visibility and the exp2 Fresnel (BRDF.hx:40-63), F0 = mix(dielectric, albedo,
// metalness) (PropsImport.hx:74). `radiance` excludes N.L and the shadow; `occlusionFactor` is
// pbrOcclusionFactor, whose Heaps default is 0 (Light.hx:10), so glTF's ambient-only occlusion
// holds. pbrResponse.ms is its CPU oracle, minus the validation a shader cannot report: roughness 0
// has no guard in Heaps either, so a material never carries it (material.ms pbrValues).
export function pbrDirect(
	albedo: Vec3f,
	metalness: float32,
	dielectric: Vec3f,
	roughness: float32,
	normal: Vec3f,
	view: Vec3f,
	light: Vec3f,
	radiance: Vec3f,
	shadow: float32,
	occlusionFactor: float32,
	occlusion: float32,
): Vec3f {
	return pbrDirectSpecular(albedo, metalness, dielectric, roughness, normal, view, light, light,
		radiance, shadow, occlusionFactor, occlusion);
}

// pbrDirect with Direct's pbrSpecularLightDirection (Lighting.hx:119-121): `specularLight` only
// feeds the half vector, as a rectangle or capsule light's representative point does, while N.L
// and the geometry term keep the diffuse `light`.
export function pbrDirectSpecular(
	albedo: Vec3f,
	metalness: float32,
	dielectric: Vec3f,
	roughness: float32,
	normal: Vec3f,
	view: Vec3f,
	light: Vec3f,
	specularLight: Vec3f,
	radiance: Vec3f,
	shadow: float32,
	occlusionFactor: float32,
	occlusion: float32,
): Vec3f {
	if (dot(radiance, radiance) <= 0.0001) {
		return vec3f(0.0);
	}
	const n = normalize(normal);
	const v = normalize(view);
	const l = normalize(light);
	const nl = clamp(dot(n, l), 0.0, 1.0);
	if (nl <= 0.0) {
		return vec3f(0.0);
	}
	const h = normalize(normalize(specularLight) + v);
	const nh = clamp(dot(n, h), 0.0, 1.0);
	const vh = clamp(dot(v, h), 0.0, 1.0);
	const nv = clamp(dot(n, v), 0.0, 1.0);
	const alpha = roughness * roughness;
	const alpha2 = alpha * alpha;
	const denominator = nh * nh * (alpha2 - 1.0) + 1.0;
	const distribution = alpha2 / (3.14159265358979 * denominator * denominator);
	const remapped = roughness + 1.0;
	const k = remapped * remapped * 0.125;
	const visibility = (1.0 / (nv * (1.0 - k) + k)) * (1.0 / (nl * (1.0 - k) + k)) * 0.25;
	const f0 = mix(dielectric, albedo, metalness);
	const fresnel = f0 + (1.0 - f0) * exp2((-5.55473 * vh - 6.98316) * vh);
	const specular = max(fresnel * (distribution * visibility), vec3f(0.0));
	const diffuse = albedo * (1.0 / 3.14159265358979) * (1.0 - metalness) * (1.0 - fresnel);
	const reach = nl * shadow * mix(1.0, occlusion, occlusionFactor);
	return (diffuse + specular) * radiance * reach;
}
