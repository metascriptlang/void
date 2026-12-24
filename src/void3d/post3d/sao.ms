import {
	Mat4x4f,
	Sampler,
	Texture2d,
	Vec2f,
	Vec2i,
	Vec3f,
	Vec4f,
	abs,
	binding,
	builtin,
	clamp,
	cos,
	cross,
	distance,
	dot,
	dpdx,
	dpdy,
	log,
	max,
	mix,
	normalize,
	pow,
	round,
	sampleType,
	saturate,
	sin,
	textureDimensions,
	textureLoad,
	textureSample,
	vec2f,
	vec2i,
	vec3f,
	vec4f,
} from "../../shader/std";
import { FullscreenAttributes } from "./fullscreen";

// ScalableAO's shader (h3d/shader/SAO.hx, McGuire's Scalable Ambient Obscurance): one tap's
// obscurance, from the tapped point's offset to the shaded point, against the shaded normal.
export function saoTap(offset: Vec3f, normal: Vec3f, radius: float32, bias: float32): float32 {
	const vv = dot(offset, offset);
	const vn = dot(offset, normal) - bias * radius;
	const radius2 = radius * radius;
	const f = max(radius2 - vv, 0.0) / radius2;
	return f * f * f * max(vn / (0.01 + vv), 0.0);
}

// SAO.sampleAO: where tap `tap` of `samples` lands on a spiral of `spiralTurns` turns turned by
// `rotation`, as a fraction of the screen radius. 6.28 is SAO's turn, kept so the taps match.
export function saoTapOffset(
	tap: int32, samples: int32, spiralTurns: int32, rotation: float32,
): Vec2f {
	const alpha = ((tap as float32) + 0.5) / (samples as float32);
	const angle = alpha * ((spiralTurns as float32) * 6.28) + rotation;
	return vec2f(cos(angle), sin(angle)) * alpha;
}

// SAO.fragment: the world radius as a fraction of the screen height at `viewDepth`, where
// `fovTan` is 1 / (2 tan(fovY / 2)).
export function saoScreenRadius(
	sampleRadius: float32, fovTan: float32, viewDepth: float32,
): float32 {
	return sampleRadius * fovTan / viewDepth;
}

// SAO's USE_SCALABLE_BIAS: the tap radius grows with the log of the tapped point's view depth.
export function saoScalableRadius(sampleRadius: float32, viewDepth: float32): float32 {
	return sampleRadius * (max(0.0, log(1.0 + viewDepth)) + 1.0);
}

// SAO.fragment: the taps' mean obscurance as the light left, sharpened by `intensity`. SAO raises
// 1 - mean before it saturates, which a mean past 1 leaves undefined; the base is clamped first.
export function saoOcclusion(sum: float32, samples: int32, intensity: float32): float32 {
	return pow(saturate(1.0 - sum / (samples as float32)), 1.0 + intensity);
}

// SAO's USE_START_FADE and USE_FADE: no occlusion nearer than `startFadeStart` or past
// `fadeEnd`, eased in over the start range and out over the end range.
export function saoFaded(
	occlusion: float32, distance: float32, startFadeStart: float32, startFadeEnd: float32,
	fadeStart: float32, fadeEnd: float32,
): float32 {
	const started = mix(1.0, occlusion,
		saturate((distance - startFadeStart) / (startFadeEnd - startFadeStart)));
	return mix(started, 1.0, saturate((distance - fadeStart) / (fadeEnd - fadeStart)));
}

// gpu3d.ms SAO_* offsets: the inverse viewProj; the camera row whose dot with a world point is
// its view depth; sampleRadius, intensity, bias and fovTan (1 / ortho height when ORTHO);
// numSamples, numSpiralTurns, ORTHO and USE_SCALABLE_BIAS; noiseScale; the
// camera position; startFadeStart, startFadeEnd, fadeStart and fadeEnd.
export struct SaoParams {
	saoInverseViewProj: Mat4x4f;
	saoViewDepth: Vec4f;
	saoRadius: Vec4f;
	saoTaps: Vec4f;
	saoNoise: Vec4f;
	saoEye: Vec4f;
	saoFade: Vec4f;
}

export struct SaoBindings {
	@binding(0) @sampleType(unfilterable_float) saoDepth: Texture2d;
	@binding(1) saoNoiseTexture: Texture2d;
	@binding(1) saoNoiseSampler: Sampler;
	@binding(0) saoParams: SaoParams;
}

// SAO.getPosition on the stored depth under `pixel`, whose NDC is `ndc`.
function saoPositionAt(b: SaoBindings, pixel: Vec2i, ndc: Vec2f): Vec3f {
	return saoPositionOf(b, ndc, textureLoad(b.saoDepth, pixel, 0).x);
}

function saoPositionOf(b: SaoBindings, ndc: Vec2f, depth: float32): Vec3f {
	const world = b.saoParams.saoInverseViewProj * vec4f(ndc.x, ndc.y, depth, 1.0);
	return world.xyz / world.w;
}

function saoViewDepthOf(b: SaoBindings, at: Vec3f): float32 {
	return dot(b.saoParams.saoViewDepth, vec4f(at, 1.0));
}

// How the surface at `pixel` runs from it to the next pixel along `step`, whose NDC is `ndcStep`
// farther: toward the neighbour whose depth and the next one's behind it foretell this pixel's
// best, so an edge between two surfaces is not taken for a slope. Off the screen there is no
// neighbour.
function saoSlope(
	b: SaoBindings, pixel: Vec2i, step: Vec2i, ndc: Vec2f, ndcStep: Vec2f,
): Vec3f {
	const last = textureDimensions(b.saoDepth, 0) - vec2i(1, 1);
	const back = pixel - step;
	const ahead = pixel + step;
	const depth = textureLoad(b.saoDepth, pixel, 0).x;
	const backDepth = textureLoad(b.saoDepth, clamp(back, vec2i(0, 0), last), 0).x;
	const aheadDepth = textureLoad(b.saoDepth, clamp(ahead, vec2i(0, 0), last), 0).x;
	const farBack = textureLoad(b.saoDepth, clamp(back - step, vec2i(0, 0), last), 0).x;
	const farAhead = textureLoad(b.saoDepth, clamp(ahead + step, vec2i(0, 0), last), 0).x;
	let backward = abs(2.0 * backDepth - farBack - depth) <
		abs(2.0 * aheadDepth - farAhead - depth);
	if (back.x < 0 || back.y < 0) {
		backward = false;
	} else if (ahead.x > last.x || ahead.y > last.y) {
		backward = true;
	}
	const here = saoPositionOf(b, ndc, depth);
	if (backward) {
		return here - saoPositionOf(b, ndc - ndcStep, backDepth);
	}
	return saoPositionOf(b, ndc + ndcStep, aheadDepth) - here;
}

// The surface's own normal, toward the camera, from the depth alone, as Filament's structure pass
// gives its SAO no normals either (utils/geometry.fs computeViewSpaceNormalHighQ); rows run down.
// PENDING3D: sao-normal-from-depth
export function saoNormalAt(
	b: SaoBindings, pixel: Vec2i, ndc: Vec2f, ndcDx: Vec2f, ndcDy: Vec2f,
): Vec3f {
	return normalize(cross(saoSlope(b, pixel, vec2i(0, 1), ndc, ndcDy),
		saoSlope(b, pixel, vec2i(1, 0), ndc, ndcDx)));
}

// SAO.fragment. A tap reads the depth at the nearest pixel, as the depth is unfilterable here, and
// finds its NDC along dpdx and dpdy, which run the way the pixel rows do on every backend.
export function saoFs(input: SaoInput, b: SaoBindings): Vec4f {
	const size = textureDimensions(b.saoDepth, 0);
	const pixel = vec2i(input.position.xy);
	const ndc = input.ndc.xy;
	const ndcDx = dpdx(ndc);
	const ndcDy = dpdy(ndc);
	const origin = saoPositionAt(b, pixel, ndc);
	const normal = saoNormalAt(b, pixel, ndc, ndcDx, ndcDy);
	const height = size.y as float32;
	const noiseUv = input.position.xy / height * b.saoParams.saoNoise.xy;
	const noise = textureSample(b.saoNoiseTexture, b.saoNoiseSampler, noiseUv).x;
	const rotation = 2.0 * 3.14159265358979 * noise;
	const radius = b.saoParams.saoRadius;
	const taps = b.saoParams.saoTaps;
	const radiusSS = taps.z == 1.0 ? radius.x * radius.w :
		saoScreenRadius(radius.x, radius.w, saoViewDepthOf(b, origin));
	const samples = taps.x as int32;
	const turns = taps.y as int32;
	let sum: float32 = 0.0;
	for (let tap = 0; tap < samples; tap++) {
		const offset = round(saoTapOffset(tap, samples, turns, rotation) * (radiusSS * height));
		const at = clamp(pixel + vec2i(offset), vec2i(0, 0), size - vec2i(1, 1));
		const q = saoPositionAt(b, at, ndc + ndcDx * offset.x + ndcDy * offset.y);
		const tapRadius = taps.w == 1.0 ? saoScalableRadius(radius.x, saoViewDepthOf(b, q)) :
			radius.x;
		sum = sum + saoTap(q - origin, normal, tapRadius, radius.z);
	}
	const fade = b.saoParams.saoFade;
	const occlusion = saoFaded(saoOcclusion(sum, samples, radius.y),
		distance(origin, b.saoParams.saoEye.xyz), fade.x, fade.y, fade.z, fade.w);
	return vec4f(occlusion, occlusion, occlusion, 1.0);
}

// The fullscreen triangle's NDC as a varying, for a pass that rebuilds positions off the screen.
export struct SaoVaryings {
	ndc: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct SaoInput {
	ndc: Vec4f;
	@builtin(position) position: Vec4f;
}

export function saoVs(input: FullscreenAttributes): SaoVaryings {
	return { ndc: vec4f(input.position, 0.0, 0.0), clip: vec4f(input.position, 0.5, 1.0) };
}
