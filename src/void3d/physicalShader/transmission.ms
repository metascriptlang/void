import {
	Vec2f,
	Vec3f,
	clamp,
	dot,
	exp,
	exp2,
	floor,
	fract,
	length,
	log,
	log2,
	max,
	mix,
	normalize,
	refract,
	saturate,
	textureDimensions,
	textureSampleLevel,
	vec2f,
	vec3f,
	vec4f,
} from "../../shader/std";
import { LitBindings, splitSum, srgbToLinear } from "../shader3d";
import { PhysicalFragmentInput } from "./vertex";
import { PhysicalSurface } from "./surface";

// volumeAttenuation: Beer's law, `inverseDistance` 0 for a volume that takes nothing.
export function beersLaw(distance: float32, color: Vec3f, inverseDistance: float32): Vec3f {
	const kept = max(color, vec3f(1.0e-6));
	const travelled = distance * inverseDistance;
	return vec3f(exp(log(kept.x) * travelled), exp(log(kept.y) * travelled),
		exp(log(kept.z) * travelled));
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
	return {
		low: w0 + w1, high: w2 + w3, lowAt: w1 / (w0 + w1) - 1.0, highAt: 1.0 + w3 / (w2 + w3),
	};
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

// getVolumeTransmissionRay, then where its end shows on screen, counted from this fragment so that
// it holds whichever way the target's rows run (clusterScreen.x is 1 where they run up).
function glassRay(
	s: PhysicalSurface, input: PhysicalFragmentInput, b: LitBindings, thickness: float32,
	ior: float32,
): GlassRay {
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
export function transmittedLight(
	s: PhysicalSurface, input: PhysicalFragmentInput, b: LitBindings, thickness: float32,
): Vec3f {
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
