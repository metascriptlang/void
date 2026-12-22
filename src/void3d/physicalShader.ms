// The stages of a material a stock pbr key cannot shade: three.js MeshPhysicalMaterial @61de141
// (src/renderers/shaders/ShaderLib/meshphysical.glsl.js and the ShaderChunk files it includes) lit by
// void3d's own lights, shadows and environment. physicalMaterial.ms links them on the stock rows whose
// vertex layout they read. Two terms three.js does not have follow the extension's own text: diffuse
// transmission, and a map per uv set. three.js reads its environment response from a table (dfgLUT);
// here it is splitSum, the analytic fit the stock pbr key uses.

import {
	Vec2f,
	Vec3f,
	Vec4f,
	abs,
	builtin,
	clamp,
	cos,
	cross,
	discard,
	dot,
	dpdx,
	dpdy,
	exp,
	exp2,
	feature,
	floor,
	fract,
	inverseSqrt,
	length,
	log,
	log2,
	mat2x2f,
	max,
	min,
	mix,
	normalize,
	pow,
	reflect,
	refract,
	saturate,
	smoothstep,
	sqrt,
	textureDimensions,
	textureSample,
	textureSampleLevel,
	transpose,
	upperLeft3x3,
	vec2f,
	vec3f,
	vec4f,
} from "../shader/std";
import {
	LitBindings,
	LitKey,
	TexturedAttributes,
	VertexBindings,
	cookieSpotSample,
	dirShadowAt,
	faceOf,
	handednessOf,
	instanceWorld,
	lightWindow,
	linearToSrgb,
	litClusterOf,
	litLightOf,
	litShapeOf,
	litTexelOf,
	recordCookieAt,
	recordShadowAt,
	shapedSample,
	shapedSpecularDir,
	skinNormal,
	skinWorld,
	splitSum,
	srgbToLinear,
	toneMapped,
	unpackedNormal,
	writtenAlpha,
} from "./shader3d";

const PI: float32 = 3.14159265358979;
const RECIPROCAL_PI: float32 = 0.318309886183791;

// `physScale` is the model matrix's scale per axis, which a volume's thickness is measured in;
// `clipX`, `clipY` and `clipW` are the camera's rows, for where a refracted ray leaves the screen.
export struct PhysicalVaryings {
	worldTangent: Vec4f;
	worldPosition: Vec3f;
	worldNormal: Vec3f;
	surfaceUvs: Vec4f;
	vertexColor: Vec4f;
	physScale: Vec3f;
	clipX: Vec4f;
	clipY: Vec4f;
	clipW: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct PhysicalFragmentInput {
	worldTangent: Vec4f;
	worldPosition: Vec3f;
	worldNormal: Vec3f;
	surfaceUvs: Vec4f;
	vertexColor: Vec4f;
	physScale: Vec3f;
	clipX: Vec4f;
	clipY: Vec4f;
	clipW: Vec4f;
	@builtin(frontFacing) frontFacing: boolean;
	@builtin(position) fragCoord: Vec4f;
}

export function physicalVs(input: TexturedAttributes, b: VertexBindings, key: LitKey): PhysicalVaryings {
	let matrix = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
	let color = input.color * input.instanceColor;
	if (key.skinned) {
		matrix = skinWorld(b, key, input.instanceRow0, input.skinJoints, input.skinWeights);
		color = input.color;
	}
	const world = matrix * vec4f(input.position, 1.0);
	const linear = upperLeft3x3(matrix);
	const rows = transpose(b.vertexParams.viewProj);
	let tangent = vec4f(0.0);
	if (key.normalMap) {
		tangent = vec4f(linear * input.tangent.xyz, input.tangent.w * handednessOf(matrix));
	}
	let uvB = input.uv;
	if (key.occlusionUvB) {
		uvB = input.uvB;
	}
	return {
		worldTangent: tangent,
		worldPosition: world.xyz,
		worldNormal: skinNormal(matrix, input.normal),
		surfaceUvs: vec4f(input.uv.x, input.uv.y, uvB.x, uvB.y),
		vertexColor: color,
		physScale: vec3f(length(linear.columns[0]), length(linear.columns[1]), length(linear.columns[2])),
		clipX: rows.columns[0],
		clipY: rows.columns[1],
		clipW: rows.columns[3],
		clip: b.vertexParams.viewProj * world,
	};
}

struct MapTexels {
	texel1: Vec4f;
	texel2: Vec4f;
	texel3: Vec4f;
	texel4: Vec4f;
	texel5: Vec4f;
	texel6: Vec4f;
	texel7: Vec4f;
}

function mapUv(uvs: Vec4f, matrix: Vec4f, offset: Vec4f): Vec2f {
	const uv = offset.z > 0.5 ? uvs.zw : uvs.xy;
	return mat2x2f(matrix.xy, matrix.zw) * uv + offset.xy;
}

// What a role reads: its map's texel, white when it has none, which leaves its factor alone.
function mapAt(texels: MapTexels, which: float32): Vec4f {
	let texel = vec4f(1.0);
	if (which > 6.5) {
		texel = texels.texel7;
	} else if (which > 5.5) {
		texel = texels.texel6;
	} else if (which > 4.5) {
		texel = texels.texel5;
	} else if (which > 3.5) {
		texel = texels.texel4;
	} else if (which > 2.5) {
		texel = texels.texel3;
	} else if (which > 1.5) {
		texel = texels.texel2;
	} else if (which > 0.5) {
		texel = texels.texel1;
	}
	return texel;
}

function uvAt(b: LitBindings, uvs: Vec4f, which: float32): Vec2f {
	let uv = uvs.xy;
	if (which > 6.5) {
		uv = mapUv(uvs, b.physicalParams.uvMatrix7, b.physicalParams.uvOffset7);
	} else if (which > 5.5) {
		uv = mapUv(uvs, b.physicalParams.uvMatrix6, b.physicalParams.uvOffset6);
	} else if (which > 4.5) {
		uv = mapUv(uvs, b.physicalParams.uvMatrix5, b.physicalParams.uvOffset5);
	} else if (which > 3.5) {
		uv = mapUv(uvs, b.physicalParams.uvMatrix4, b.physicalParams.uvOffset4);
	} else if (which > 2.5) {
		uv = mapUv(uvs, b.physicalParams.uvMatrix3, b.physicalParams.uvOffset3);
	} else if (which > 1.5) {
		uv = mapUv(uvs, b.physicalParams.uvMatrix2, b.physicalParams.uvOffset2);
	} else if (which > 0.5) {
		uv = mapUv(uvs, b.physicalParams.uvMatrix1, b.physicalParams.uvOffset1);
	}
	return uv;
}

struct TangentFrame {
	along: Vec3f;
	across: Vec3f;
}

// normal_pars_fragment.glsl.js getTangentFrame, which a mesh with no TANGENT takes: the directions
// `uv` grows in over the surface. The screen's y runs up on GL and down elsewhere, which turns both
// derivatives' cross product, so its side of `normal` says which way they run. glTF's v runs down the
// image, so the bitangent is turned as GLTFLoader.js assignFinalMaterial turns normalScale.y.
function derivedFrame(position: Vec3f, normal: Vec3f, uv: Vec2f): TangentFrame {
	const q0 = dpdx(position);
	const q1 = dpdy(position);
	const st0 = dpdx(uv);
	const st1 = dpdy(uv);
	const q1perp = cross(q1, normal);
	const q0perp = cross(normal, q0);
	const t = q1perp * st0.x + q0perp * st1.x;
	const s = q1perp * st0.y + q0perp * st1.y;
	const longest = max(dot(t, t), dot(s, s));
	const side: float32 = dot(cross(q0, q1), normal) < 0.0 ? -1.0 : 1.0;
	const scale: float32 = longest == 0.0 ? 0.0 : side * inverseSqrt(max(longest, 1.0e-30));
	return { along: t * scale, across: s * -scale };
}

// The mesh's own tangents when it has them (their w is never 0), and on a flipped back face the whole
// frame turned, as normal_fragment_begin.glsl.js turns it.
function frameOf(derived: TangentFrame, normal: Vec3f, tangent: Vec4f, face: float32): TangentFrame {
	let along = derived.along;
	let across = derived.across;
	if (tangent.w != 0.0) {
		along = normalize(tangent.xyz);
		across = normalize(cross(normal, along)) * (tangent.w < 0.0 ? -face : face);
	}
	return { along: along * face, across: across * face };
}

function bentNormal(frame: TangentFrame, normal: Vec3f, texel: Vec3f, scale: float32): Vec3f {
	const mapped = unpackedNormal(texel);
	return normalize(frame.along * (mapped.x * scale) + frame.across * (mapped.y * scale) +
		normal * mapped.z);
}

// common.glsl.js F_Schlick.
function schlickWeight(vh: float32): float32 {
	return exp2((-5.55473 * vh - 6.98316) * vh);
}

export function schlick(f0: Vec3f, f90: float32, vh: float32): Vec3f {
	const weight = schlickWeight(vh);
	return f0 * (1.0 - weight) + vec3f(f90 * weight);
}

// iridescence_fragment.glsl.js: Belcour and Barla's thin film, evaluated in Fourier space.
function spectralSensitivity(difference: float32, shift: Vec3f): Vec3f {
	const phase = 2.0 * PI * difference * 1.0e-9;
	const position = vec3f(1.6810e+06, 1.7953e+06, 2.2084e+06);
	const variance = vec3f(4.3278e+09, 9.3046e+09, 6.6121e+09);
	const value = vec3f(5.4856e-13, 4.4201e-13, 5.2481e-13);
	const falloff = vec3f(exp(-(phase * phase) * variance.x), exp(-(phase * phase) * variance.y),
		exp(-(phase * phase) * variance.z));
	const wave = vec3f(cos(position.x * phase + shift.x), cos(position.y * phase + shift.y),
		cos(position.z * phase + shift.z));
	const amplitude = vec3f(sqrt(2.0 * PI * variance.x), sqrt(2.0 * PI * variance.y),
		sqrt(2.0 * PI * variance.z));
	const second = 9.7470e-14 * sqrt(2.0 * PI * 4.5282e+09) * cos(2.2399e+06 * phase + shift.x) *
		exp(-4.5282e+09 * (phase * phase));
	const xyz = (value * amplitude * wave * falloff + vec3f(second, 0.0, 0.0)) / 1.0685e-7;
	return vec3f(
		3.2404542 * xyz.x - 1.5371385 * xyz.y - 0.4985314 * xyz.z,
		-0.9692660 * xyz.x + 1.8760108 * xyz.y + 0.0415560 * xyz.z,
		0.0556434 * xyz.x - 0.2040259 * xyz.y + 1.0572252 * xyz.z,
	);
}

function squared(x: float32): float32 {
	return x * x;
}

export function filmFresnel(filmIor: float32, cosTheta1: float32, thickness: float32, baseF0: Vec3f): Vec3f {
	const ior = mix(1.0, filmIor, smoothstep(0.0, 0.03, thickness));
	const cosTheta2Squared = 1.0 - squared(1.0 / ior) * (1.0 - squared(cosTheta1));
	if (cosTheta2Squared < 0.0) {
		return vec3f(1.0);
	}
	const cosTheta2 = sqrt(cosTheta2Squared);
	const r0 = squared((ior - 1.0) / (ior + 1.0));
	const weight1 = schlickWeight(cosTheta1);
	const r12 = r0 * (1.0 - weight1) + weight1;
	const t121 = 1.0 - r12;
	const phi21: float32 = ior < 1.0 ? 0.0 : PI;
	const f0 = clamp(baseF0, vec3f(0.0), vec3f(0.9999));
	const rootF0 = vec3f(sqrt(f0.x), sqrt(f0.y), sqrt(f0.z));
	const baseIor = (vec3f(1.0) + rootF0) / (vec3f(1.0) - rootF0);
	const step1 = (baseIor - vec3f(ior)) / (baseIor + vec3f(ior));
	const r23 = schlick(step1 * step1, 1.0, cosTheta2);
	const phi23 = vec3f(
		baseIor.x < ior ? PI : 0.0, baseIor.y < ior ? PI : 0.0, baseIor.z < ior ? PI : 0.0,
	);
	const difference = 2.0 * ior * thickness * cosTheta2;
	const phi = vec3f(phi21) + phi23;
	const r123 = clamp(r12 * r23, vec3f(1.0e-5), vec3f(0.9999));
	const root123 = vec3f(sqrt(r123.x), sqrt(r123.y), sqrt(r123.z));
	const rs = squared(t121) * r23 / (vec3f(1.0) - r123);
	const c0 = vec3f(r12) + rs;
	const c1 = (rs - vec3f(t121)) * root123;
	const c2 = c1 * root123;
	const reflected = c0 + c1 * 2.0 * spectralSensitivity(difference, phi) +
		c2 * 2.0 * spectralSensitivity(2.0 * difference, 2.0 * phi);
	return max(reflected, vec3f(0.0));
}

// lights_physical_pars_fragment.glsl.js Schlick_to_F0.
function f0OfSchlick(f: Vec3f, f90: float32, vh: float32): Vec3f {
	const x = clamp(1.0 - vh, 0.0, 1.0);
	const x5 = clamp(x * squared(x * x), 0.0, 0.9999);
	return (f - vec3f(f90 * x5)) / (1.0 - x5);
}

// PhysicalMaterial of lights_physical_pars_fragment.glsl.js, with what every light reads of the view.
struct PhysicalSurface {
	normal: Vec3f;
	eye: Vec3f;
	albedo: Vec3f;
	diffuse: Vec3f;
	metalness: float32;
	roughness: float32;
	dielectric: Vec3f;
	blended: Vec3f;
	f90: float32;
	compensation: Vec3f;
	coatNormal: Vec3f;
	coat: float32;
	coatRoughness: float32;
	sheenColor: Vec3f;
	sheenRoughness: float32;
	film: float32;
	filmF: Vec3f;
	filmDielectricF0: Vec3f;
	filmMetalF0: Vec3f;
	alphaT: float32;
	along: Vec3f;
	across: Vec3f;
	anisotropy: float32;
	retro: float32;
	through: float32;
	throughColor: Vec3f;
	transmission: float32;
}

// The light under the clearcoat, and the clearcoat's own.
struct PhysicalLight {
	under: Vec3f;
	coat: Vec3f;
}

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

function brightest(color: Vec3f): float32 {
	return max(color.x, max(color.y, color.z));
}

// RE_Direct_Physical. `radiance` holds the light's shadow and falloff and not its N.L.
// KHR_materials_diffuse_transmission: the share `through` of the diffuse light leaves the far side, so
// it is the light that reaches the back of the surface.
function physicalDirect(s: PhysicalSurface, light: Vec3f, toward: Vec3f, radiance: Vec3f): PhysicalLight {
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
		fresnel = mix(fresnel, schlick(s.dielectric, s.f90, saturate(dot(mirrored, mirroredH))), s.retro);
	}
	const reflected = irradiance * s.diffuse * (1.0 - s.through);
	const passed = radiance * saturate(-facing) * s.throughColor * s.through;
	const diffuse = (reflected + passed) * RECIPROCAL_PI * (vec3f(1.0) - fresnel) * (1.0 - s.transmission);
	return { under: diffuse + irradiance * specular * s.compensation + sheen, coat: coat };
}

struct Scattering {
	single: Vec3f;
	multiple: Vec3f;
}

// computeMultiscattering.
function scatteringOf(response: Vec2f, f0: Vec3f, f90: float32): Scattering {
	const single = f0 * response.x + vec3f(f90 * response.y);
	const lost = 1.0 - (response.x + response.y);
	const average = f0 + (vec3f(1.0) - f0) * 0.047619;
	return { single: single, multiple: single * average / (vec3f(1.0) - lost * average) * lost };
}

// aomap_fragment.glsl.js: computeSpecularOcclusion and computeMultiBounceOcclusion.
function specularOcclusion(nv: float32, occlusion: float32, roughness: float32): float32 {
	return saturate(pow(nv + occlusion, exp2(-16.0 * roughness - 1.0)) - 1.0 + occlusion);
}

function bouncedOcclusion(visibility: float32, albedo: Vec3f): Vec3f {
	const a = 2.0404 * albedo - vec3f(0.3324);
	const b = -4.7951 * albedo + vec3f(0.6417);
	const c = 2.7552 * albedo + vec3f(0.6903);
	return max(vec3f(visibility), ((visibility * a + b) * visibility + c) * visibility);
}

function turnedToMap(d: Vec3f, turn: Vec4f): Vec3f {
	return vec3f(d.x * turn.z - d.z * turn.w, d.y, d.x * turn.w + d.z * turn.z);
}

function environmentAlong(b: LitBindings, direction: Vec3f, normal: Vec3f, roughness: float32): Vec3f {
	const turn = b.frameParams.envParams;
	const bent = normalize(mix(direction, normal, squared(squared(roughness))));
	return textureSampleLevel(b.envSpecular, b.envSampler, turnedToMap(bent, turn), roughness * turn.y).rgb *
		turn.x;
}

// RE_IndirectDiffuse_Physical and RE_IndirectSpecular_Physical under the attached environment, or the
// flat ambient when none is, which is reflected too (lights_pars_begin.glsl.js getIndirectLightRadiance).
function physicalIndirect(s: PhysicalSurface, b: LitBindings, occlusion: float32): PhysicalLight {
	const turn = b.frameParams.envParams;
	const nv = saturate(dot(s.normal, s.eye));
	let irradiance = srgbToLinear(b.lightParams.ambient.rgb);
	let behind = irradiance;
	let radiance = irradiance;
	let coatRadiance = irradiance;
	if (turn.x > 0.0) {
		irradiance = textureSampleLevel(b.envDiffuse, b.envSampler, turnedToMap(s.normal, turn), 0.0).rgb *
			turn.x;
		behind = textureSampleLevel(b.envDiffuse, b.envSampler, turnedToMap(-s.normal, turn), 0.0).rgb *
			turn.x;
		// getIBLAnisotropyRadiance bends the normal the reflection is taken about.
		let about = s.normal;
		if (s.anisotropy > 0.0) {
			const lean = normalize(cross(cross(s.across, s.eye), s.across));
			about = normalize(mix(lean, s.normal,
				squared(squared(1.0 - s.anisotropy * (1.0 - s.roughness)))));
		}
		radiance = environmentAlong(b, reflect(-s.eye, about), about, s.roughness);
		if (s.retro > 0.0) {
			radiance = mix(radiance, environmentAlong(b, s.eye, about, s.roughness), s.retro);
		}
		if (s.coat > 0.0) {
			coatRadiance = environmentAlong(b, reflect(-s.eye, s.coatNormal), s.coatNormal, s.coatRoughness);
		}
	}
	const response = splitSum(s.roughness, nv);
	const dielectric = scatteringOf(response, mix(s.dielectric, s.filmDielectricF0, s.film), s.f90);
	const metal = scatteringOf(response, mix(s.albedo, s.filmMetalF0, s.film), s.f90);
	const kept = vec3f(1.0) - dielectric.single - dielectric.multiple;
	let sheen = vec3f(0.0);
	let shaded: float32 = 1.0;
	const sheened = brightest(s.sheenColor);
	if (sheened > 0.0) {
		const albedo = sheenAlbedo(nv, s.sheenRoughness);
		sheen = irradiance * s.sheenColor * albedo;
		shaded = 1.0 - sheened * albedo;
	}
	const diffuse = (irradiance * s.diffuse * (1.0 - s.through) + behind * s.throughColor * s.through) *
		kept * (shaded * (1.0 - s.transmission)) * bouncedOcclusion(occlusion, s.diffuse);
	const scattered = mix(dielectric.single + dielectric.multiple, metal.single + metal.multiple, s.metalness);
	const specular = radiance * scattered * shaded *
		bouncedOcclusion(specularOcclusion(nv, occlusion, s.roughness), s.blended);
	const coatNv = saturate(dot(s.coatNormal, s.eye));
	const coatResponse = splitSum(s.coatRoughness, coatNv);
	return {
		under: diffuse + specular + sheen * occlusion,
		coat: coatRadiance * (0.04 * coatResponse.x + coatResponse.y) *
			specularOcclusion(coatNv, occlusion, s.coatRoughness),
	};
}

// volumeAttenuation: Beer's law, `inverseDistance` 0 for a volume that takes nothing.
export function beersLaw(distance: float32, color: Vec3f, inverseDistance: float32): Vec3f {
	const kept = max(color, vec3f(1.0e-6));
	const travelled = distance * inverseDistance;
	return vec3f(exp(log(kept.x) * travelled), exp(log(kept.y) * travelled), exp(log(kept.z) * travelled));
}

struct CubicWeights {
	low: float32;
	high: float32;
	lowAt: float32;
	highAt: float32;
}

function cubicWeights(a: float32): CubicWeights {
	const w0 = (a * (a * (-a + 3.0) - 3.0) + 1.0) / 6.0;
	const w1 = (a * a * (3.0 * a - 6.0) + 4.0) / 6.0;
	const w2 = (a * (a * (-3.0 * a + 3.0) + 3.0) + 1.0) / 6.0;
	const w3 = a * a * a / 6.0;
	return { low: w0 + w1, high: w2 + w3, lowAt: w1 / (w0 + w1) - 1.0, highAt: 1.0 + w3 / (w2 + w3) };
}

// transmission_pars_fragment.glsl.js bicubic, of the scene's copy at one whole level.
function sceneCubic(b: LitBindings, uv: Vec2f, level: float32): Vec3f {
	const full = textureDimensions(b.specularTexture, 0);
	const shrink = exp2(-level);
	const size = max(floor(vec2f(full.x as float32, full.y as float32) * shrink), vec2f(1.0));
	const at = uv * size + 0.5;
	const whole = floor(at);
	const part = fract(at);
	const x = cubicWeights(part.x);
	const y = cubicWeights(part.y);
	const p0 = (vec2f(whole.x + x.lowAt, whole.y + y.lowAt) - 0.5) / size;
	const p1 = (vec2f(whole.x + x.highAt, whole.y + y.lowAt) - 0.5) / size;
	const p2 = (vec2f(whole.x + x.lowAt, whole.y + y.highAt) - 0.5) / size;
	const p3 = (vec2f(whole.x + x.highAt, whole.y + y.highAt) - 0.5) / size;
	const above = textureSampleLevel(b.specularTexture, b.mapSampler7, p0, level).rgb * x.low +
		textureSampleLevel(b.specularTexture, b.mapSampler7, p1, level).rgb * x.high;
	const below = textureSampleLevel(b.specularTexture, b.mapSampler7, p2, level).rgb * x.low +
		textureSampleLevel(b.specularTexture, b.mapSampler7, p3, level).rgb * x.high;
	return above * y.low + below * y.high;
}

// getTransmissionSample, in linear light: an LDR scene is stored encoded and exposed (toneMapped),
// so its colour is decoded and the exposure taken off; a tone curve on it is not undone.
function sceneBehind(b: LitBindings, uv: Vec2f, roughness: float32, ior: float32): Vec3f {
	const width = textureDimensions(b.specularTexture, 0).x as float32;
	const level = log2(width) * roughness * clamp(ior * 2.0 - 2.0, 0.0, 1.0);
	const lower = floor(level);
	const color = mix(sceneCubic(b, uv, lower), sceneCubic(b, uv, lower + 1.0), level - lower);
	const tone = b.frameParams.frame;
	return tone.z == 1.0 ? color : srgbToLinear(color) / max(tone.y, 1.0e-4);
}

struct GlassRay {
	uv: Vec2f;
	travelled: float32;
}

// getVolumeTransmissionRay, then where its end shows on screen, counted from this fragment so that it
// holds whichever way the target's rows run (clusterScreen.x is 1 where they run up).
function glassRay(s: PhysicalSurface, input: PhysicalFragmentInput, b: LitBindings, thickness: float32,
	ior: float32): GlassRay {
	const ray = normalize(refract(-s.eye, s.normal, 1.0 / ior)) * thickness * input.physScale;
	const from = vec4f(input.worldPosition, 1.0);
	const to = vec4f(input.worldPosition + ray, 1.0);
	const here = vec2f(dot(input.clipX, from), dot(input.clipY, from)) / dot(input.clipW, from);
	const there = vec2f(dot(input.clipX, to), dot(input.clipY, to)) / dot(input.clipW, to);
	const full = textureDimensions(b.specularTexture, 0);
	const at = input.fragCoord.xy / vec2f(full.x as float32, full.y as float32);
	const up: float32 = b.lightParams.clusterScreen.x > 0.5 ? 0.5 : -0.5;
	return { uv: at + (there - here) * vec2f(0.5, up), travelled: length(ray) };
}

// getIBLVolumeRefraction. Dispersion reads the scene once per primary, each bent by its own index.
function transmittedLight(s: PhysicalSurface, input: PhysicalFragmentInput, b: LitBindings,
	thickness: float32): Vec3f {
	const glass = b.physicalParams.physGlass;
	const ior = max(b.physicalParams.physCoat.w, 1.0);
	const color = b.physicalParams.physAttenuation.rgb;
	const middle = glassRay(s, input, b, thickness, ior);
	let seen = sceneBehind(b, middle.uv, s.roughness, ior);
	let kept = beersLaw(middle.travelled, color, glass.w);
	if (glass.z > 0.0) {
		const spread = (ior - 1.0) * 0.025 * glass.z;
		const red = glassRay(s, input, b, thickness, ior - spread);
		const blue = glassRay(s, input, b, thickness, ior + spread);
		seen = vec3f(sceneBehind(b, red.uv, s.roughness, ior - spread).x, seen.y,
			sceneBehind(b, blue.uv, s.roughness, ior + spread).z);
		kept = vec3f(beersLaw(red.travelled, color, glass.w).x, kept.y,
			beersLaw(blue.travelled, color, glass.w).z);
	}
	const response = splitSum(s.roughness, saturate(dot(s.normal, s.eye)));
	const reflected = s.blended * response.x + vec3f(s.f90 * response.y);
	return (vec3f(1.0) - reflected) * s.diffuse * kept * seen;
}

// What a fragment reads off its neighbours: the frames of a mesh with no tangents, and how fast the
// normal turns (lights_physical_fragment.glsl.js geometryRoughness).
export struct PhysicalSlopes {
	along: Vec3f;
	across: Vec3f;
	coatAlong: Vec3f;
	coatAcross: Vec3f;
	curved: float32;
}

function slopesOf(input: PhysicalFragmentInput, b: LitBindings): PhysicalSlopes {
	const roles0 = b.physicalParams.roles0;
	const roles1 = b.physicalParams.roles1;
	const roles4 = b.physicalParams.roles4;
	const uvs = input.surfaceUvs;
	const outward = normalize(input.worldNormal);
	const facing = outward * faceOf(b.physicalParams.physGrain.w, input.frontFacing);
	const normalUv = uvAt(b, uvs, roles0.z > 0.5 ? roles0.z : (roles1.w > 0.5 ? roles1.w : roles4.x));
	const derived = derivedFrame(input.worldPosition, facing, normalUv);
	const coatDerived = derivedFrame(input.worldPosition, facing, uvAt(b, uvs, roles1.w));
	const slope = max(abs(dpdx(outward)), abs(dpdy(outward)));
	return {
		along: derived.along, across: derived.across,
		coatAlong: coatDerived.along, coatAcross: coatDerived.across,
		curved: max(slope.x, max(slope.y, slope.z)),
	};
}

export function physicalFs(input: PhysicalFragmentInput, b: LitBindings, key: LitKey): Vec4f {
	return physicalColor(input, b, key, slopesOf(input, b));
}

export function physicalColor(
	input: PhysicalFragmentInput, b: LitBindings, key: LitKey, slopes: PhysicalSlopes,
): Vec4f {
	const params = b.physicalParams.physSurface;
	const roles0 = b.physicalParams.roles0;
	const roles1 = b.physicalParams.roles1;
	const roles2 = b.physicalParams.roles2;
	const roles3 = b.physicalParams.roles3;
	const roles4 = b.physicalParams.roles4;
	const uvs = input.surfaceUvs;
	const glass = b.physicalParams.physGlass;
	// The maps by number, whatever role a stock key gives the slot. With transmission, map 7 is the
	// scene's copy and no role reads it.
	const texels: MapTexels = {
		texel1: textureSample(b.baseTexture, b.baseSampler, uvAt(b, uvs, 1.0)),
		texel2: textureSample(b.metalRoughTexture, b.mapSampler2, uvAt(b, uvs, 2.0)),
		texel3: textureSample(b.occlusionTexture, b.mapSampler3, uvAt(b, uvs, 3.0)),
		texel4: textureSample(b.emissiveTexture, b.mapSampler4, uvAt(b, uvs, 4.0)),
		texel5: textureSample(b.normalTexture, b.mapSampler5, uvAt(b, uvs, 5.0)),
		texel6: textureSample(b.mapTexture6, b.mapSampler6, uvAt(b, uvs, 6.0)),
		texel7: textureSample(b.specularTexture, b.mapSampler7, uvAt(b, uvs, 7.0)),
	};

	const baseTexel = mapAt(texels, roles0.x);
	const base = b.physicalParams.physBase;
	const alpha = base.a * input.vertexColor.a * baseTexel.a;
	if (key.cutout) {
		if (alpha < params.w) {
			discard();
		}
	}
	const albedo = base.rgb * srgbToLinear(input.vertexColor.rgb) * srgbToLinear(baseTexel.rgb);

	const flags = b.physicalParams.physGrain.w;
	const face = faceOf(flags, input.frontFacing);
	const outward = normalize(input.worldNormal);
	const surfaceNormal = outward * face;
	const derived: TangentFrame = { along: slopes.along, across: slopes.across };
	const tangents = frameOf(derived, outward, input.worldTangent, face);
	let n = surfaceNormal;
	if (roles0.z > 0.5) {
		n = bentNormal(tangents, surfaceNormal, mapAt(texels, roles0.z).rgb, b.physicalParams.physEmissive.w);
	}
	let coatNormal = surfaceNormal;
	if (roles1.w > 0.5) {
		const coatDerived: TangentFrame = { along: slopes.coatAlong, across: slopes.coatAcross };
		const coatTangents = frameOf(coatDerived, outward, input.worldTangent, face);
		coatNormal = bentNormal(coatTangents, surfaceNormal, mapAt(texels, roles1.w).rgb,
			b.physicalParams.physCoat.z);
	}

	// lights_physical_fragment.glsl.js.
	const curved = slopes.curved;
	const metalRough = mapAt(texels, roles0.y);
	const metalness = params.x * metalRough.b;
	const roughness = min(max(params.y * metalRough.g, 0.045) + curved, 1.0);
	const occlusion = 1.0 + params.z * (mapAt(texels, roles0.w).r - 1.0);
	const coatParams = b.physicalParams.physCoat;
	const ior = coatParams.w;
	const specularParams = b.physicalParams.physSpecular;
	const strength = specularParams.w * mapAt(texels, roles2.z).a;
	const tint = specularParams.rgb * srgbToLinear(mapAt(texels, roles2.w).rgb);
	const dielectric = min(squared((ior - 1.0) / (ior + 1.0)) * tint, vec3f(1.0)) * strength;
	const blended = mix(dielectric, albedo, metalness);
	const eye = normalize(b.frameParams.cameraPosition.xyz - input.worldPosition);
	const nv = saturate(dot(n, eye));
	const response = splitSum(roughness, nv);

	const filmParams = b.physicalParams.physFilm;
	const filmThickness = roles3.w > 0.5
		? mix(filmParams.z, filmParams.w, mapAt(texels, roles3.w).g) : filmParams.w;
	let film = filmThickness > 0.0 ? saturate(filmParams.x * mapAt(texels, roles3.z).r) : 0.0;
	let filmDielectric = vec3f(0.0);
	let filmMetal = vec3f(0.0);
	if (film > 0.0) {
		filmDielectric = filmFresnel(filmParams.y, nv, filmThickness, dielectric);
		filmMetal = filmFresnel(filmParams.y, nv, filmThickness, albedo);
	}

	const grain = b.physicalParams.physGrain;
	let lean = grain.xy;
	if (roles4.x > 0.5) {
		const polar = mapAt(texels, roles4.x).rgb;
		const turned = polar.xy * 2.0 - 1.0;
		const direction = turned / max(length(turned), 1.0e-6);
		lean = vec2f(grain.x * direction.x - grain.y * direction.y,
			grain.y * direction.x + grain.x * direction.y) * polar.z;
	}
	const anisotropy = saturate(length(lean));
	const heading = anisotropy > 0.0 ? lean / max(length(lean), 1.0e-6) : vec2f(1.0, 0.0);

	const thickness = glass.y * mapAt(texels, roles3.y).g;
	const through = grain.z * mapAt(texels, roles4.y).a;
	const throughColor = b.physicalParams.physThrough.rgb * srgbToLinear(mapAt(texels, roles4.z).rgb) *
		beersLaw(thickness * brightest(input.physScale), b.physicalParams.physAttenuation.rgb, glass.w);
	const transmission = glass.x * mapAt(texels, roles3.x).r;
	const surface: PhysicalSurface = {
		normal: n,
		eye: eye,
		albedo: albedo,
		diffuse: albedo * (1.0 - metalness),
		metalness: metalness,
		roughness: roughness,
		dielectric: dielectric,
		blended: blended,
		f90: mix(strength, 1.0, metalness),
		compensation: vec3f(1.0) + blended * (1.0 / max(response.x + response.y, 1.0e-4) - 1.0),
		coatNormal: coatNormal,
		coat: saturate(coatParams.x * mapAt(texels, roles1.y).r),
		coatRoughness: min(max(coatParams.y * mapAt(texels, roles1.z).g, 0.045) + curved, 1.0),
		sheenColor: b.physicalParams.physSheen.rgb * srgbToLinear(mapAt(texels, roles2.x).rgb),
		sheenRoughness: clamp(b.physicalParams.physSheen.w, 0.0001, 1.0) * mapAt(texels, roles2.y).a,
		film: film,
		filmF: mix(filmDielectric, filmMetal, metalness),
		filmDielectricF0: f0OfSchlick(filmDielectric, 1.0, nv),
		filmMetalF0: f0OfSchlick(filmMetal, 1.0, nv),
		alphaT: mix(roughness * roughness, 1.0, anisotropy * anisotropy),
		along: tangents.along * heading.x + tangents.across * heading.y,
		across: tangents.across * heading.x - tangents.along * heading.y,
		anisotropy: anisotropy,
		retro: saturate(b.physicalParams.physAttenuation.w * mapAt(texels, roles4.w).r),
		through: through,
		throughColor: throughColor * (1.0 - metalness),
		transmission: transmission,
	};

	const position = input.worldPosition;
	const indirect = physicalIndirect(surface, b, occlusion);
	let under = indirect.under;
	let coat = indirect.coat;
	const dir = b.lightParams.dirLight;
	// A light behind a surface that lets it through is shadowed from the far side's offset.
	let shadow: float32 = 1.0;
	if (key.shadowed) {
		const side: float32 = through > 0.0 && dot(surfaceNormal, dir.xyz) < 0.0 ? -1.0 : 1.0;
		shadow = dirShadowAt(position, surfaceNormal * side, b, key);
	}
	if (dir.w > 0.0) {
		const sun = physicalDirect(surface, dir.xyz, dir.xyz,
			srgbToLinear(b.lightParams.dirColor.rgb) * (dir.w * shadow));
		under = under + sun.under;
		coat = coat + sun.coat;
	}
	for (let k = 0; k < (b.lightParams.dirCount.x as int32); k++) {
		const fill = b.lightParams.fillLights[k];
		const lit = physicalDirect(surface, fill.xyz, fill.xyz,
			srgbToLinear(b.lightParams.fillColors[k].rgb) * fill.w);
		under = under + lit.under;
		coat = coat + lit.coat;
	}
	const mirrored = reflect(-eye, n);
	const cluster = litClusterOf(input.fragCoord.xy, position, b);
	for (let k = 0; k < cluster.y + cluster.z; k++) {
		const i = litLightOf(b, cluster, k);
		const at = litTexelOf(b, i, 0);
		const tint = litTexelOf(b, i, 1);
		const shape = litShapeOf(b, key, i);
		const cookie = recordCookieAt(position, b, key, i);
		let toward = at.xyz - position;
		let highlight = toward;
		let reach = lightWindow(length(toward), tint.a);
		if (cookie.w > 0.5) {
			const sample = cookieSpotSample(position, at, tint);
			toward = sample.xyz;
			highlight = sample.xyz;
			reach = sample.w;
		} else if (shape.w > 0.5) {
			const second = litTexelOf(b, i, 3);
			const third = litTexelOf(b, i, 4);
			const sample = shapedSample(position, n, at, tint, shape, second, third, litTexelOf(b, i, 5));
			toward = sample.xyz;
			highlight = shapedSpecularDir(position, mirrored, sample.xyz, at, shape, second, third);
			reach = sample.w;
		}
		if (reach > 0.0) {
			const side: float32 = through > 0.0 && dot(surfaceNormal, toward) < 0.0 ? -1.0 : 1.0;
			const lit = physicalDirect(surface, toward, highlight, srgbToLinear(tint.rgb) * cookie.rgb *
				(reach * at.w * recordShadowAt(position, surfaceNormal * side, b, key, i)));
			under = under + lit.under;
			coat = coat + lit.coat;
		}
	}

	if (transmission > 0.0) {
		under = under + transmittedLight(surface, input, b, thickness) * transmission;
	}
	under = under + b.physicalParams.physEmissive.rgb * srgbToLinear(mapAt(texels, roles1.x).rgb);
	const coatFresnel = schlick(vec3f(0.04), 1.0, saturate(dot(coatNormal, eye)));
	const light = under * (vec3f(1.0) - surface.coat * coatFresnel) + coat * surface.coat;
	return vec4f(toneMapped(linearToSrgb(light), b.frameParams.frame), writtenAlpha(flags, alpha));
}

// A cutout caster: alpha as physicalFs cuts it. gltfPhysicalRead.ms gives the base map slot 1.
export function physicalShadowFs(input: PhysicalFragmentInput, b: LitBindings, key: LitKey): void {
	if (key.cutout) {
		let texel = vec4f(1.0);
		if (b.physicalParams.roles0.x > 0.5) {
			texel = textureSample(b.baseTexture, b.baseSampler, uvAt(b, input.surfaceUvs, 1.0));
		}
		if (b.physicalParams.physBase.a * input.vertexColor.a * texel.a < b.physicalParams.physSurface.w) {
			discard();
		}
	}
}
