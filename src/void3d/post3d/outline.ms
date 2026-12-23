import {
	Sampler,
	Texture2d,
	Vec2f,
	Vec2i,
	Vec3f,
	Vec4f,
	abs,
	binding,
	clamp,
	cos,
	dot,
	max,
	min,
	mix,
	normalize,
	round,
	sampleType,
	sin,
	textureDimensions,
	textureLoad,
	textureSample,
	vec2f,
	vec2i,
	vec3f,
	vec4f,
} from "../../shader/std";
import { PostInput } from "./fullscreen";

// outlineEdge: width, clip-depth threshold, normal dot threshold, stored-depth scale;
// outlineDepthMap.x: stored-depth bias.
export struct OutlineMaskParams {
	outlineEdge: Vec4f;
	outlineDepthMap: Vec4f;
}

export struct OutlineMaskBindings {
	@binding(0) outlineNormal: Texture2d;
	@binding(1) @sampleType(unfilterable_float) outlineDepth: Texture2d;
	@binding(0) outlineMaskParams: OutlineMaskParams;
}

export const OUTLINE_OFFSETS: Vec2i[4] = [vec2i(1, 0), vec2i(-1, 0), vec2i(0, 1), vec2i(0, -1)];

function outlinePixel(p: Vec2i, size: Vec2i): Vec2i {
	return clamp(p, vec2i(0, 0), size - vec2i(1, 1));
}

function outlineDepthAt(b: OutlineMaskBindings, p: Vec2i, size: Vec2i): float32 {
	return textureLoad(b.outlineDepth, outlinePixel(p, size), 0).x *
		b.outlineMaskParams.outlineEdge.w + b.outlineMaskParams.outlineDepthMap.x;
}

function outlineNormalAt(b: OutlineMaskBindings, p: Vec2i): Vec4f {
	return textureLoad(b.outlineNormal, p, 0);
}

// Visible opaque normal/depth only, so no discarded face can expose a second depth layer. A
// silhouette is inside the nearest surface; a crease straddles two visible normals.
export function outlineMaskFs(input: PostInput, b: OutlineMaskBindings): Vec4f {
	const edge = b.outlineMaskParams.outlineEdge;
	const size = textureDimensions(b.outlineNormal, 0);
	const p = vec2i(input.position.xy);
	const center = outlineNormalAt(b, p);
	let coverage: float32 = 0.0;
	const n = center.w > 0.5 ? normalize(center.xyz * 2.0 - 1.0) : vec3f(0.0);
	const depth = outlineDepthAt(b, p, size);
	for (let i = 0; i < 4; i++) {
		const silhouette = p + vec2i(round(vec2f(OUTLINE_OFFSETS[i]) * edge.x));
		const silhouetteDelta = outlineDepthAt(b, silhouette, size) - depth;
		const silhouetteNormal = outlineNormalAt(b, outlinePixel(silhouette, size));
		const crease = p + vec2i(round(vec2f(OUTLINE_OFFSETS[i]) * max(1.0, edge.x * 0.5)));
		const neighbor = outlineNormalAt(b, outlinePixel(crease, size));
		const creaseDelta = outlineDepthAt(b, crease, size) - depth;
		const nq = neighbor.w > 0.5 ? normalize(neighbor.xyz * 2.0 - 1.0) : vec3f(0.0);
		const distinctNormal = center.x != neighbor.x || center.y != neighbor.y ||
			center.z != neighbor.z;
		if (center.w > 0.5 && (silhouetteNormal.w < 0.5 || silhouetteDelta > edge.y ||
			neighbor.w > 0.5 && abs(creaseDelta) < edge.y && distinctNormal &&
				dot(n, nq) < edge.z)) {
			coverage = 1.0;
		}
	}
	return vec4f(coverage);
}

// outlineColor premultiplied RGBA; outlineMix.x the blend.
export struct OutlineMixParams {
	outlineColor: Vec4f;
	outlineMix: Vec4f;
}

export struct OutlineMixBindings {
	@binding(0) outlineLit: Texture2d;
	@binding(1) outlineMask: Texture2d;
	@binding(1) outlineLinearSampler: Sampler;
	@binding(0) outlineMixParams: OutlineMixParams;
}

function maskTap(b: OutlineMixBindings, uv: Vec2f): Vec3f {
	return textureSample(b.outlineMask, b.outlineLinearSampler, uv).xyz;
}

// Heaps pass/FXAA.hx's direction, taps and range selection, unchanged, on grayscale coverage.
export function outlineMixFs(input: PostInput, b: OutlineMixBindings): Vec4f {
	const size = textureDimensions(b.outlineMask, 0);
	const delta = 1.0 / vec2f(size);
	const tuv = input.position.xy * delta;
	const nw = maskTap(b, tuv + vec2f(-1.0, -1.0) * delta);
	const ne = maskTap(b, tuv + vec2f(1.0, -1.0) * delta);
	const sw = maskTap(b, tuv + vec2f(-1.0, 1.0) * delta);
	const se = maskTap(b, tuv + vec2f(1.0, 1.0) * delta);
	const mid = maskTap(b, tuv);
	const lumA = vec3f(0.299, 0.587, 0.114);
	const lumNW = dot(nw, lumA);
	const lumNE = dot(ne, lumA);
	const lumSW = dot(sw, lumA);
	const lumSE = dot(se, lumA);
	const lumMid = dot(mid, lumA);
	const lumMin = min(lumMid, min(min(lumNW, lumNE), min(lumSW, lumSE)));
	const lumMax = max(lumMid, max(max(lumNW, lumNE), max(lumSW, lumSE)));
	let dir = vec2f(-(lumNW + lumNE - (lumSW + lumSE)), lumNW + lumSW - (lumNE + lumSE));
	const dirReduce = max((lumNW + lumNE + lumSW + lumSE) * (0.25 / 128.0), 1.0 / 8.0);
	const rcpDirMin = 1.0 / (min(abs(dir.x), abs(dir.y)) + dirReduce);
	dir = min(vec2f(8.0), max(vec2f(-8.0), dir * rcpDirMin)) * delta;
	const rgbA = (maskTap(b, tuv + dir * (1.0 / 3.0 - 0.5)) +
		maskTap(b, tuv + dir * (2.0 / 3.0 - 0.5))) * 0.5;
	const rgbB = rgbA * 0.5 + (maskTap(b, tuv + dir * -0.5) + maskTap(b, tuv + dir * 0.5)) * 0.25;
	const lumB = dot(rgbB, lumA);
	const inRange: float32 = lumB > lumMin && -lumB > -lumMax ? 1.0 : 0.0;
	const filtered = mix(rgbA, rgbB, inRange);
	const lit = textureLoad(b.outlineLit, vec2i(input.position.xy), 0);
	return mix(lit, b.outlineMixParams.outlineColor * filtered.x, b.outlineMixParams.outlineMix.x);
}

// outlineWidth.x the radius in pixels, .y above 0.5 to grow the uncovered side instead.
export struct OutlineWidthParams {
	outlineWidth: Vec4f;
}

export struct OutlineWidthBindings {
	@binding(0) outlineWidthMask: Texture2d;
	@binding(0) outlineWidthSampler: Sampler;
	@binding(0) outlineWidthParams: OutlineWidthParams;
}

export function outlineWidthFs(input: PostInput, b: OutlineWidthBindings): Vec4f {
	const width = b.outlineWidthParams.outlineWidth;
	const delta = 1.0 / vec2f(textureDimensions(b.outlineWidthMask, 0));
	const uv = input.position.xy * delta;
	const own = textureSample(b.outlineWidthMask, b.outlineWidthSampler, uv).x;
	let maximum = width.y > 0.5 ? 1.0 - own : own;
	let angle: float32 = 0.0;
	for (let i = 0; i < 48; i++) {
		angle += 6.283185307179586 / 48.0;
		const displacement = vec2f(cos(angle), sin(angle)) * width.x * delta;
		const current =
			textureSample(b.outlineWidthMask, b.outlineWidthSampler, uv + displacement).x;
		maximum = max(maximum, width.y > 0.5 ? 1.0 - current : current);
	}
	const coverage = width.y > 0.5 ? 1.0 - maximum : maximum;
	return vec4f(coverage);
}
