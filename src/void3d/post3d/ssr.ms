// Heaps' screen-space reflections (h3d/shader/pbr/SSR.hx and h3d/shader/HZB.hx @61ac399b, after
// Skyth's in Godot), as fragment stages: every store of its compute shader is to its own pixel, and
// WebGL2 has no compute. Points are in the world and depths along the camera's forward, where Heaps
// has view space; its frame's rows run down as uv does here.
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
	clamp,
	cross,
	distance,
	dot,
	exp2,
	floor,
	fract,
	length,
	location,
	log2,
	max,
	min,
	mix,
	normalize,
	pow,
	reflect,
	sampleType,
	saturate,
	smoothstep,
	sqrt,
	tan,
	textureLoad,
	textureSampleLevel,
	vec2f,
	vec2i,
	vec3f,
	vec4f,
} from "../../shader/std";
import { PostInput } from "./fullscreen";

// Past this roughness nothing is traced; the reflection fades from 0.5 to it.
export const SSR_ROUGHEST: float32 = 0.7;
// SSR.outputMipLevel holds a level over 14 in eight bits.
export const SSR_LEVELS: float32 = 14.0;

// ssrLevel.xy: the size of the level read, z and w what a stored depth is added to and multiplied
// by.
export struct SsrLevelParams {
	ssrLevel: Vec4f;
}

export struct SsrDepthBindings {
	@binding(0) @sampleType(unfilterable_float) ssrSource: Texture2d;
	@binding(0) ssrLevelParams: SsrLevelParams;
}

export function ssrDepthFs(input: PostInput, b: SsrDepthBindings): Vec4f {
	const level = b.ssrLevelParams.ssrLevel;
	const stored = textureLoad(b.ssrSource, vec2i(input.position.xy), 0).x;
	return vec4f(level.z + level.w * stored, 0.0, 0.0, 1.0);
}

function nearestOf(b: SsrDepthBindings, held: float32, at: Vec2i): float32 {
	const last = vec2i(b.ssrLevelParams.ssrLevel.xy) - vec2i(1, 1);
	return min(held, textureLoad(b.ssrSource, clamp(at, vec2i(0, 0), last), 0).x);
}

// HZB.fragment for a depth that grows away from the eye: the nearest of the texels under this one,
// three wide where the level above has an odd side.
export function ssrNearestFs(input: PostInput, b: SsrDepthBindings): Vec4f {
	const at = vec2i(floor(input.position.xy) * 2.0);
	const size = b.ssrLevelParams.ssrLevel.xy;
	let depth = nearestOf(b, 1.0, at);
	depth = nearestOf(b, depth, at + vec2i(1, 0));
	depth = nearestOf(b, depth, at + vec2i(0, 1));
	depth = nearestOf(b, depth, at + vec2i(1, 1));
	const wide = fract(size.x * 0.5) > 0.0;
	const tall = fract(size.y * 0.5) > 0.0;
	if (wide) {
		depth = nearestOf(b, depth, at + vec2i(2, 0));
		depth = nearestOf(b, depth, at + vec2i(2, 1));
	}
	if (tall) {
		depth = nearestOf(b, depth, at + vec2i(0, 2));
		depth = nearestOf(b, depth, at + vec2i(1, 2));
	}
	if (wide && tall) {
		depth = nearestOf(b, depth, at + vec2i(2, 2));
	}
	return vec4f(depth, 0.0, 0.0, 1.0);
}

// ssrViewDepth: the row whose dot with a world point is its depth in front of the eye. ssrEye.w: 1
// for an orthographic camera. ssrSize: the frame's size and the pyramid's levels. ssrMarch: SSR's
// stepCount, fadeInExponent, fadeOutExponent and marginSize. ssrHit: its depthTolerance,
// distanceBias and distancePowerBias.
export struct SsrParams {
	ssrViewProj: Mat4x4f;
	ssrInverseViewProj: Mat4x4f;
	ssrViewDepth: Vec4f;
	ssrEye: Vec4f;
	ssrSize: Vec4f;
	ssrMarch: Vec4f;
	ssrHit: Vec4f;
}

export struct SsrBindings {
	@binding(0) @sampleType(unfilterable_float) ssrNearest: Texture2d;
	@binding(1) ssrNormal: Texture2d;
	@binding(2) ssrFrame: Texture2d;
	@binding(2) ssrFrameSampler: Sampler;
	@binding(0) ssrParams: SsrParams;
}

export struct SsrOutput {
	@location(0) color: Vec4f;
	@location(1) level: Vec4f;
}

// SSR.computeViewPos, of (u, v, depth).
export function ssrPointAt(b: SsrBindings, at: Vec3f): Vec3f {
	const world =
		b.ssrParams.ssrInverseViewProj * vec4f(at.x * 2.0 - 1.0, 1.0 - at.y * 2.0, at.z, 1.0);
	return world.xyz / world.w;
}

// SSR.computeScreenPos.
export function ssrScreenOf(b: SsrBindings, point: Vec3f): Vec3f {
	const clip = b.ssrParams.ssrViewProj * vec4f(point, 1.0);
	const ndc = clip.xyz / clip.w;
	return vec3f(ndc.x * 0.5 + 0.5, 0.5 - ndc.y * 0.5, ndc.z);
}

function ssrViewDepthOf(b: SsrBindings, point: Vec3f): float32 {
	return dot(b.ssrParams.ssrViewDepth, vec4f(point, 1.0));
}

function ssrDepthAt(b: SsrBindings, pixel: Vec2i): float32 {
	const last = vec2i(b.ssrParams.ssrSize.xy) - vec2i(1, 1);
	return textureLoad(b.ssrNearest, clamp(pixel, vec2i(0, 0), last), 0).x;
}

function ssrNormalAt(b: SsrBindings, pixel: Vec2i): Vec3f {
	return textureLoad(b.ssrNormal, pixel, 0).xyz * 2.0 - 1.0;
}

// SSR.computeGeometricNormal along one axis: from the pixel toward the neighbour whose depth and
// the next one's foretell this pixel's best.
function ssrSlope(b: SsrBindings, pixel: Vec2i, step: Vec2i, depth: float32, here: Vec3f): Vec3f {
	const back = ssrDepthAt(b, pixel - step);
	const farBack = ssrDepthAt(b, pixel - step * 2);
	const ahead = ssrDepthAt(b, pixel + step);
	const farAhead = ssrDepthAt(b, pixel + step * 2);
	const backward = abs(2.0 * back - farBack - depth) < abs(2.0 * ahead - farAhead - depth);
	const side: float32 = backward ? -1.0 : 1.0;
	const uv = (vec2f(pixel) + vec2f(step) * side + 0.5) / b.ssrParams.ssrSize.xy;
	return (ssrPointAt(b, vec3f(uv, backward ? back : ahead)) - here) * side;
}

function ssrCellsAt(b: SsrBindings, level: int32): Vec2f {
	return max(floor(b.ssrParams.ssrSize.xy * exp2(-(level as float32))), vec2f(1.0));
}

function ssrWay(component: float32): float32 {
	return component < 0.0 ? -1.0 : 1.0;
}

// How far along `ray` from `start` the cell holding `at` ends, a hair past its edge.
function ssrCellEnd(at: Vec2f, cells: Vec2f, start: Vec3f, ray: Vec3f): float32 {
	const way = vec2f(ssrWay(ray.x), ssrWay(ray.y));
	const ends = (floor(at * cells) + saturate(way)) / cells + way * 0.000001;
	const reach = (ends - start.xy) / ray.xy;
	return min(reach.x, reach.y);
}

// How far along `ray` it leaves the frame.
export function ssrReach(start: Vec3f, ray: Vec3f): float32 {
	const ends = max(-start.xy / ray.xy, (vec2f(1.0) - start.xy) / ray.xy);
	return min(ends.x, ends.y);
}

// SSR.main's loop: from cell to cell, a level coarser after a miss and a level finer after a hit,
// until the finest level hits or the steps run out. `ray` moves one depth unit a step of 1.
export function ssrMarchTo(b: SsrBindings, start: Vec3f, ray: Vec3f): float32 {
	const reach = ssrReach(start, ray);
	const levels = b.ssrParams.ssrSize.z as int32;
	const toward = ray.z <= 0.0;
	let along = ssrCellEnd(start.xy, ssrCellsAt(b, 0), start, ray);
	let level = 0;
	let left = b.ssrParams.ssrMarch.x as int32;
	while (level >= 0 && left > 0 && along < reach) {
		const at = start + ray * along;
		const cells = ssrCellsAt(b, level);
		const cell = clamp(floor(at.xy * cells), vec2f(0.0), cells - 1.0);
		const depth = textureLoad(b.ssrNearest, vec2i(cell), level).x;
		const meets = (depth - start.z) * ray.z;
		const ends = ssrCellEnd(at.xy, cells, start, ray);
		let hit = toward ? along <= meets : meets <= ends;
		let finer = hit ? -1 : 1;
		if (level == 0) {
			const behind =
				ssrViewDepthOf(b, ssrPointAt(b, at)) -
				ssrViewDepthOf(b, ssrPointAt(b, vec3f(at.xy, depth)));
			if (behind > b.ssrParams.ssrHit.x) {
				hit = false;
				finer = 0;
			}
		}
		if (!hit) {
			along = ends;
		} else if (!toward) {
			along = max(along, meets);
		}
		level = min(level + finer, levels - 1);
		left = left - 1;
	}
	return along;
}

// SSR's marginBlend: 0 at the frame's edge, 1 a `margin` of the two sides' sum inside it.
export function ssrMargin(pixel: Vec2f, size: Vec2f, margin: float32): float32 {
	const inside = min(pixel, size - pixel);
	const wide = (size.x + size.y) * margin;
	return smoothstep(0.0, max(wide * wide, 0.0001), inside.x * inside.y);
}

// The level of the blurred reflections a surface of `roughness` reads after a ray `reach` of the
// frame long: the radius of the circle in the cone's end, SSR's with its cone length divided out.
export function ssrLevelOf(
	roughness: float32,
	reach: float32,
	side: float32,
	levels: float32,
): float32 {
	const near = pow(clamp(1.25 - reach, 0.0, 1.0), 0.2);
	if (roughness <= 0.001) {
		return 0.0;
	}
	const wide = 2.0 * tan(min(roughness, 0.999) * 3.14159265358979 * 0.5);
	const radius = (reach * wide * (sqrt(wide * wide + 4.0) - wide)) / 4.0;
	return clamp(log2((radius * side) / 16.0 + 1.0), 0.0, levels - 1.0) * near;
}

// A component no ray divides by zero with.
function ssrMoving(component: float32): float32 {
	return component < 0.0 ? min(component, -0.0000000001) : max(component, 0.0000000001);
}

// SSR.main's validity, without its fades: whether the ray that ended at `at` met the surface drawn
// there.
function ssrMet(
	b: SsrBindings,
	start: Vec3f,
	ray: Vec3f,
	along: float32,
	hitPixel: Vec2i,
	leaves: Vec3f,
): boolean {
	const at = start + ray * along;
	const hitDepth = ssrDepthAt(b, hitPixel);
	if (along >= ssrReach(start, ray) || hitDepth >= 1.0) {
		return false;
	}
	const moved = abs(ray.xy * along) * b.ssrParams.ssrSize.xy;
	if (moved.x < 2.0 && moved.y < 2.0 && dot(leaves, ssrNormalAt(b, hitPixel)) >= 0.0) {
		return false;
	}
	const reached = ssrPointAt(b, at);
	const hit = b.ssrParams.ssrHit;
	const tolerance = hit.x + hit.y * pow(max(ssrViewDepthOf(b, reached), 0.0), hit.z);
	return distance(reached, ssrPointAt(b, vec3f(at.xy, hitDepth))) < tolerance;
}

// SSR.main. A ray that met nothing still writes its level, as Heaps' does, so a rough surface takes
// the blurred reflections of its neighbours there.
export function ssrTraceFs(input: PostInput, b: SsrBindings): SsrOutput {
	const pixel = vec2i(input.position.xy);
	const size = b.ssrParams.ssrSize.xy;
	const depth = ssrDepthAt(b, pixel);
	const surface = textureLoad(b.ssrNormal, pixel, 0);
	const roughness = surface.w * 2.0 - 1.0;
	if (depth >= 1.0 || roughness <= 0.0 || roughness >= SSR_ROUGHEST) {
		return { color: vec4f(0.0), level: vec4f(0.0) };
	}
	const seen = ssrPointAt(b, vec3f((vec2f(pixel) + 0.5) / size, depth));
	const normal = normalize(surface.xyz * 2.0 - 1.0);
	const flat = normalize(
		cross(
			ssrSlope(b, pixel, vec2i(0, 1), depth, seen),
			ssrSlope(b, pixel, vec2i(1, 0), depth, seen),
		),
	);
	const point = seen + flat * (1.0 - pow(saturate(dot(normal, flat)), 8.0));
	const start = ssrScreenOf(b, point);
	const forward = b.ssrParams.ssrViewDepth.xyz;
	const eye = b.ssrParams.ssrEye;
	const sight = eye.w == 1.0 ? forward : normalize(point - eye.xyz);
	let leaves = normalize(reflect(sight, normal));
	if (dot(leaves, flat) < 0.0) {
		leaves = normalize(reflect(leaves, flat));
	}
	let farther = point + leaves;
	const ahead = ssrViewDepthOf(b, farther);
	if (ahead < 0.0) {
		farther = farther - (leaves / dot(forward, leaves)) * (ahead - 0.00001);
	}
	const run = ssrScreenOf(b, farther) - start;
	const ray = vec3f(ssrMoving(run.x), ssrMoving(run.y), ssrMoving(run.z)) / abs(ssrMoving(run.z));

	const along = ssrMarchTo(b, start, ray);
	const at = start + ray * along;
	const hitPixel = vec2i(clamp(at.xy, vec2f(0.0), vec2f(1.0)) * size);
	const march = b.ssrParams.ssrMarch;
	const reach = length(ray.xy * along);
	const fades =
		(march.y == 0.0 ? 1.0 : pow(saturate(reach), march.y)) *
		(march.z == 0.0 ? 1.0 : pow(saturate(1.0 - reach), march.z));
	let validity: float32 = 0.0;
	if (ssrMet(b, start, ray, along, hitPixel, leaves)) {
		validity =
			(1.0 - smoothstep(0.5, SSR_ROUGHEST, roughness)) *
			ssrMargin(vec2f(hitPixel), size, march.w) *
			(fades > 0.999 ? 1.0 : fades);
	}
	const frame = textureSampleLevel(b.ssrFrame, b.ssrFrameSampler, at.xy, 0.0).rgb;
	const level = ssrLevelOf(roughness, reach, max(size.x, size.y), b.ssrParams.ssrSize.z);
	return { color: vec4f(frame, 1.0) * validity, level: vec4f(level / SSR_LEVELS, 0.0, 0.0, 1.0) };
}

// ssrBlur: one texel of the level read and one of the level drawn. ssrBlurLevel.x: the level drawn.
export struct SsrBlurParams {
	ssrBlur: Vec4f;
	ssrBlurLevel: Vec4f;
}

export struct SsrBlurBindings {
	@binding(0) ssrSharper: Texture2d;
	@binding(0) ssrSharperSampler: Sampler;
	@binding(0) ssrBlurParams: SsrBlurParams;
}

// SSRFilter.weights, `off` texels from the middle.
export function ssrBlurWeight(off: int32): float32 {
	const away = off < 0 ? -off : off;
	return away == 0
		? 0.21460642856237303
		: away == 1
			? 0.18987923288883812
			: away == 2
				? 0.1315141208431224
				: 0.07130343198685299;
}

// SSRFilter: a level of the reflections from the one above, where a texel that reflected nothing
// counts for less in the first levels.
export function ssrBlurFs(input: PostInput, b: SsrBlurBindings): Vec4f {
	const blur = b.ssrBlurParams.ssrBlur;
	const middle = input.position.xy * blur.zw;
	const least = saturate(b.ssrBlurParams.ssrBlurLevel.x * 0.2);
	let sum = vec4f(0.0);
	for (let row = -3; row <= 3; row++) {
		for (let column = -3; column <= 3; column++) {
			const off = vec2f(column as float32, row as float32);
			const texel = textureSampleLevel(
				b.ssrSharper,
				b.ssrSharperSampler,
				middle + off * blur.xy,
				0.0,
			);
			sum =
				sum +
				texel * (ssrBlurWeight(row) * ssrBlurWeight(column) * mix(least, 1.0, texel.a));
		}
	}
	return sum;
}

export struct SsrResolveBindings {
	@binding(0) ssrReflections: Texture2d;
	@binding(0) ssrReflectionsSampler: Sampler;
	@binding(1) ssrLevels: Texture2d;
	@binding(0) ssrLevelParams: SsrLevelParams;
}

// SSRResolve: the reflections at the level the surface's roughness asked for, drawn over the frame.
export function ssrResolveFs(input: PostInput, b: SsrResolveBindings): Vec4f {
	const level = textureLoad(b.ssrLevels, vec2i(input.position.xy), 0).x * SSR_LEVELS;
	const uv = input.position.xy / b.ssrLevelParams.ssrLevel.xy;
	return textureSampleLevel(b.ssrReflections, b.ssrReflectionsSampler, uv, floor(level + 0.5));
}
