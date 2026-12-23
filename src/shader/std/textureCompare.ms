import { Wrap } from "../../gpu/state";
import { Vec2f, Vec3f } from "./floatVectors";
import { checkedLayer, depthPasses } from "./texels";
import { checkedOffset, cubeFaceIndex, cubeFaceUv, sampleAt } from "./textureFilter";
import { textureSample } from "./textureSample";
import {
	Sampler,
	SamplerComparison,
	Texture2d,
	TextureDepth2d,
	TextureDepth2dArray,
	TextureDepthCube,
} from "./textures";
import { Vec2i } from "./vectors";

// The comparison runs per texel before the filter mixes the results (PCF), so the compared
// texels become a color texture whose x is the result, and textureSample does the rest.
function comparedTexels(
	sampler: SamplerComparison,
	reference: float32,
	texels: float32[],
	first: int32,
	size: Vec2i,
): Texture2d {
	let compared: float32[] = [];
	for (let i = 0; i < size.x * size.y; i++) {
		compared.push(depthPasses(sampler.compare, reference, texels[first + i]));
		compared.push(0.0);
		compared.push(0.0);
		compared.push(0.0);
	}
	return { width: size.x, height: size.y, texels: compared };
}

function plainSampler(sampler: SamplerComparison): Sampler {
	return { nearest: sampler.nearest, wrap: sampler.wrap };
}

export function textureSampleCompare(
	texture: TextureDepth2d,
	sampler: SamplerComparison,
	uv: Vec2f,
	reference: float32,
): float32 {
	const size: Vec2i = { x: texture.width, y: texture.height };
	const compared = comparedTexels(sampler, reference, texture.texels, 0, size);
	return textureSample(compared, plainSampler(sampler), uv).x;
}

export function textureSampleCompare(
	texture: TextureDepth2dArray,
	sampler: SamplerComparison,
	uv: Vec2f,
	layer: int32,
	reference: float32,
): float32 {
	checkedLayer("textureSampleCompare", layer, texture.layers);
	const size: Vec2i = { x: texture.width, y: texture.height };
	const compared = comparedTexels(sampler, reference, texture.texels,
		layer * texture.width * texture.height, size);
	return textureSample(compared, plainSampler(sampler), uv).x;
}

export function textureSampleCompare(
	texture: TextureDepthCube,
	sampler: SamplerComparison,
	dir: Vec3f,
	reference: float32,
): float32 {
	const size: Vec2i = { x: texture.size, y: texture.size };
	const compared = comparedTexels(sampler, reference, texture.texels,
		cubeFaceIndex(dir) * texture.size * texture.size, size);
	const clamped: Sampler = { nearest: sampler.nearest, wrap: Wrap.Clamp };
	return textureSample(compared, clamped, cubeFaceUv(dir)).x;
}

// A CPU depth texture has one level, so the level form compares as textureSampleCompare does.
export function textureSampleCompareLevel(
	texture: TextureDepth2d,
	sampler: SamplerComparison,
	uv: Vec2f,
	reference: float32,
): float32 {
	return textureSampleCompare(texture, sampler, uv, reference);
}

export function textureSampleCompareLevel(
	texture: TextureDepth2dArray,
	sampler: SamplerComparison,
	uv: Vec2f,
	layer: int32,
	reference: float32,
): float32 {
	return textureSampleCompare(texture, sampler, uv, layer, reference);
}

export function textureSampleCompareLevel(
	texture: TextureDepthCube,
	sampler: SamplerComparison,
	dir: Vec3f,
	reference: float32,
): float32 {
	return textureSampleCompare(texture, sampler, dir, reference);
}

export function textureSampleCompare(
	texture: TextureDepth2d,
	sampler: SamplerComparison,
	uv: Vec2f,
	reference: float32,
	offset: Vec2i,
): float32 {
	const size: Vec2i = { x: texture.width, y: texture.height };
	const compared = comparedTexels(sampler, reference, texture.texels, 0, size);
	return sampleAt(compared, plainSampler(sampler), uv, checkedOffset(offset)).x;
}

export function textureSampleCompare(
	texture: TextureDepth2dArray,
	sampler: SamplerComparison,
	uv: Vec2f,
	layer: int32,
	reference: float32,
	offset: Vec2i,
): float32 {
	checkedLayer("textureSampleCompare", layer, texture.layers);
	const size: Vec2i = { x: texture.width, y: texture.height };
	const compared = comparedTexels(sampler, reference, texture.texels,
		layer * texture.width * texture.height, size);
	return sampleAt(compared, plainSampler(sampler), uv, checkedOffset(offset)).x;
}

export function textureSampleCompareLevel(
	texture: TextureDepth2d,
	sampler: SamplerComparison,
	uv: Vec2f,
	reference: float32,
	offset: Vec2i,
): float32 {
	return textureSampleCompare(texture, sampler, uv, reference, offset);
}

export function textureSampleCompareLevel(
	texture: TextureDepth2dArray,
	sampler: SamplerComparison,
	uv: Vec2f,
	layer: int32,
	reference: float32,
	offset: Vec2i,
): float32 {
	return textureSampleCompare(texture, sampler, uv, layer, reference, offset);
}
