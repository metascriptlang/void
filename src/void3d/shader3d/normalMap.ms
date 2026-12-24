import {
	Vec2f,
	Vec3f,
	Vec4f,
	abs,
	clamp,
	cross,
	dot,
	max,
	mix,
	normalize,
	sqrt,
	textureSample,
	textureSampleLevel,
	vec3f,
} from "../../shader/std";
import { LitBindings } from "./bindings";

// three d4ea9b9 normal_vertex.glsl.js:9 and normal_fragment_begin/maps: glTF's tangent, w the
// bitangent's sign, and on a flipped back face the whole frame turns with the normal.
export function mappedNormal(normal: Vec3f, tangent: Vec4f, face: float32, texel: Vec3f): Vec3f {
	const t = normalize(tangent.xyz);
	const sign: float32 = tangent.w < 0.0 ? -1.0 : 1.0;
	const bitangent = normalize(cross(normal, t)) * sign;
	const mapped = unpackedNormal(texel);
	return normalize(mapped.x * t + mapped.y * bitangent + mapped.z * normal) * face;
}

// A map of two channels (BC5, EAC RG11) reads 0 in blue on every backend, which glTF 2.0 §3.9.3
// keeps no tangent-space normal at, so its z is the one that makes a unit vector: three 61de141
// normal_fragment_maps.glsl.js USE_PACKED_NORMALMAP.
export function unpackedNormal(texel: Vec3f): Vec3f {
	const mapped = texel * 2.0 - 1.0;
	const z: float32 = texel.z > 0.0 ? mapped.z : sqrt(max(1.0 - dot(mapped.xy, mapped.xy), 0.0));
	return vec3f(mapped.x, mapped.y, z);
}

// Heaps' Parallax layer count (Parallax.hx:40): `steps` at a grazing view down to MIN_LAYERS 6
// head-on, where PbrMaterial turns a step count of 0 into MAX_LAYERS 24 (PbrMaterial.hx:361).
export function parallaxLayers(viewZ: float32, steps: float32): float32 {
	const most: float32 = steps > 0.0 ? steps : 24.0;
	return mix(most, 6.0, clamp(abs(viewZ), 0.0, 1.0));
}

// Heaps' Parallax (h3d/shader/Parallax.hx) at the material's step count, reading the height
// from the pbr-maps texture's alpha as PbrMaterial hands it its props texture. Its bitangent is
// n x t where NormalMap's is n x t * -w, so it is mappedNormal's negated: the tangent's w still
// turns it on a mirrored island, where Heaps leaves that to invertBasis.
export function parallaxUv(
	b: LitBindings,
	uv: Vec2f,
	view: Vec3f,
	normal: Vec3f,
	tangent: Vec4f,
	amount: float32,
	steps: float32,
): Vec2f {
	const t = normalize(tangent.xyz);
	const sign: float32 = tangent.w < 0.0 ? -1.0 : 1.0;
	const bitangent = normalize(cross(normal, t)) * -sign;
	const viewNs = normalize(vec3f(dot(view, t), dot(view, bitangent), dot(view, normal)));
	const layers = parallaxLayers(viewNs.z, steps);
	const layerDepth = 1.0 / layers;
	const delta = viewNs.xy * (-amount / (viewNs.z * layers));
	let at = uv;
	let depth = 1.0 - textureSampleLevel(b.metalRoughTexture, b.baseSampler, at, 0.0).a;
	let layer: float32 = 0.0;
	while (layer < depth) {
		at = at + delta;
		depth = 1.0 - textureSampleLevel(b.metalRoughTexture, b.baseSampler, at, 0.0).a;
		layer = layer + layerDepth;
	}
	const previous = at - delta;
	const after = depth - layer;
	const before = 1.0 - textureSample(b.metalRoughTexture, b.baseSampler, previous).a - layer +
		layerDepth;
	return mix(at, previous, after / (after - before));
}
