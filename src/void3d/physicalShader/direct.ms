import {
	Vec3f,
	dot,
	exp,
	length,
	max,
	mix,
	normalize,
	pow,
	reflect,
	saturate,
	sqrt,
	vec3f,
} from "../../shader/std";
import { PI, RECIPROCAL_PI, brightest } from "./scalars";
import { schlick } from "./fresnel";
import { PhysicalSurface, PhysicalLight } from "./surface";

function smithCorrelated(alpha: float32, nl: float32, nv: float32): float32 {
	const a2 = alpha * alpha;
	const gv = nl * sqrt(a2 + (1.0 - a2) * nv * nv);
	const gl = nv * sqrt(a2 + (1.0 - a2) * nl * nl);
	return 0.5 / max(gv + gl, 1.0e-6);
}

function ggx(alpha: float32, nh: float32): float32 {
	const a2 = alpha * alpha;
	const denominator = nh * nh * (a2 - 1.0) + 1.0;
	return RECIPROCAL_PI * a2 / (denominator * denominator);
}

// BRDF_GGX, `toward` the direction the light's highlight comes from.
function specularBrdf(s: PhysicalSurface, l: Vec3f, toward: Vec3f, eye: Vec3f): Vec3f {
	const alpha = s.roughness * s.roughness;
	const h = normalize(toward + eye);
	const nl = saturate(dot(s.normal, l));
	const nv = saturate(dot(s.normal, eye));
	const nh = saturate(dot(s.normal, h));
	const vh = saturate(dot(eye, h));
	const fresnel = mix(schlick(s.blended, s.f90, vh), s.filmF, s.film);
	let lobe = smithCorrelated(alpha, nl, nv) * ggx(alpha, nh);
	if (s.anisotropy > 0.0) {
		const alphaT = max(s.alphaT, alpha);
		const gv = nl * length(vec3f(alphaT * dot(s.along, eye), alpha * dot(s.across, eye), nv));
		const gl = nv * length(vec3f(alphaT * dot(s.along, l), alpha * dot(s.across, l), nl));
		const a2 = alphaT * alpha;
		const v = vec3f(alpha * dot(s.along, h), alphaT * dot(s.across, h), a2 * nh);
		const w2 = a2 / max(dot(v, v), 1.0e-12);
		lobe = 0.5 / max(gv + gl, 1.0e-6) * (RECIPROCAL_PI * a2 * w2 * w2);
	}
	return fresnel * lobe;
}

// IBLSheenBRDF: the sheen's albedo, a curve fitted to the Charlie lobe over the hemisphere.
export function sheenAlbedo(nv: float32, roughness: float32): float32 {
	const r2 = roughness * roughness;
	const inverted = 1.0 / (roughness + 0.1);
	const a = -1.9362 + 1.0678 * roughness + 0.4573 * r2 - 0.8469 * inverted;
	const b = -0.6014 + 0.5538 * roughness - 0.4670 * r2 - 0.1255 * inverted;
	return saturate(exp(a * nv + b));
}

function sheenBrdf(s: PhysicalSurface, l: Vec3f, toward: Vec3f): Vec3f {
	const h = normalize(toward + s.eye);
	const nl = saturate(dot(s.normal, l));
	const nv = saturate(dot(s.normal, s.eye));
	const nh = saturate(dot(s.normal, h));
	const inverted = 1.0 / max(s.sheenRoughness * s.sheenRoughness, 1.0e-6);
	const sine2 = max(1.0 - nh * nh, 0.0078125);
	const distribution = (2.0 + inverted) * pow(sine2, inverted * 0.5) / (2.0 * PI);
	const visibility = saturate(1.0 / max(4.0 * (nl + nv - nl * nv), 1.0e-6));
	return s.sheenColor * (distribution * visibility);
}

// RE_Direct_Physical. `radiance` holds the light's shadow and falloff and not its N.L.
// KHR_materials_diffuse_transmission: the share `through` of the diffuse light leaves the far side,
// so it is the light that reaches the back of the surface.
export function physicalDirect(
	s: PhysicalSurface, light: Vec3f, toward: Vec3f, radiance: Vec3f,
): PhysicalLight {
	const l = normalize(light);
	const highlight = normalize(toward);
	const facing = dot(s.normal, l);
	const h = normalize(highlight + s.eye);
	const vh = saturate(dot(s.eye, h));
	let coat = vec3f(0.0);
	if (s.coat > 0.0) {
		const alpha = s.coatRoughness * s.coatRoughness;
		const nl = saturate(dot(s.coatNormal, l));
		const nv = saturate(dot(s.coatNormal, s.eye));
		const nh = saturate(dot(s.coatNormal, h));
		coat = radiance * schlick(vec3f(0.04), 1.0, vh) *
			(nl * smithCorrelated(alpha, nl, nv) * ggx(alpha, nh));
	}
	let irradiance = radiance * saturate(facing);
	let sheen = vec3f(0.0);
	const sheened = brightest(s.sheenColor);
	if (sheened > 0.0) {
		sheen = irradiance * sheenBrdf(s, l, highlight);
		const albedo = max(sheenAlbedo(saturate(dot(s.normal, s.eye)), s.sheenRoughness),
			sheenAlbedo(saturate(facing), s.sheenRoughness));
		irradiance = irradiance * (1.0 - sheened * albedo);
	}
	let specular = specularBrdf(s, l, highlight, s.eye);
	let fresnel = schlick(s.dielectric, s.f90, vh);
	if (s.retro > 0.0) {
		const mirrored = reflect(-s.eye, s.normal);
		const mirroredH = normalize(highlight + mirrored);
		specular = mix(specular, specularBrdf(s, l, highlight, mirrored), s.retro);
		fresnel = mix(fresnel, schlick(s.dielectric, s.f90, saturate(dot(mirrored, mirroredH))),
			s.retro);
	}
	const reflected = irradiance * s.diffuse * (1.0 - s.through);
	const passed = radiance * saturate(-facing) * s.throughColor * s.through;
	const diffuse = (reflected + passed) * RECIPROCAL_PI * (vec3f(1.0) - fresnel) *
		(1.0 - s.transmission);
	return { under: diffuse + irradiance * specular * s.compensation + sheen, coat: coat };
}
