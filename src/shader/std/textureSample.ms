import { Wrap } from "../../gpu/state";
import { Vec2f, Vec3f, Vec4f } from "./floatVectors";
import { checkedLayer } from "./texels";
import {
	checkedOffset,
	cubeFaceIndex,
	cubeFaceOf,
	cubeFaceUv,
	layerOf,
	rowOf,
	sample3d,
	sampleAt,
} from "./textureFilter";
import {
	Sampler,
	Texture1d,
	Texture2d,
	Texture2dArray,
	Texture3d,
	TextureCube,
	TextureDepth2d,
	TextureDepth2dArray,
	TextureDepthCube,
} from "./textures";
import { Vec2i, Vec3i } from "./vectors";

export function textureSample(
	texture: Texture2dArray,
	sampler: Sampler,
	uv: Vec2f,
	layer: int32,
): Vec4f {
	return textureSample(layerOf("textureSample", texture, layer), sampler, uv);
}

// WGSL's textureSampleLevel, textureSampleBias and textureSampleGrad choose the mip level: given,
// biased, or from given derivatives. The Vulkan specification's "Level-of-Detail Operation" clamps
// that level to the image's levels, and a CPU texture has one, so each samples as textureSample.
export function textureSampleLevel(
	texture: Texture2d,
	sampler: Sampler,
	uv: Vec2f,
	level: float32,
): Vec4f {
	return textureSample(texture, sampler, uv);
}

export function textureSampleBias(
	texture: Texture2d,
	sampler: Sampler,
	uv: Vec2f,
	bias: float32,
): Vec4f {
	return textureSample(texture, sampler, uv);
}

export function textureSampleGrad(
	texture: Texture2d,
	sampler: Sampler,
	uv: Vec2f,
	ddx: Vec2f,
	ddy: Vec2f,
): Vec4f {
	return textureSample(texture, sampler, uv);
}

export function textureSampleLevel(
	texture: Texture2dArray,
	sampler: Sampler,
	uv: Vec2f,
	layer: int32,
	level: float32,
): Vec4f {
	return textureSample(layerOf("textureSampleLevel", texture, layer), sampler, uv);
}

export function textureSampleBias(
	texture: Texture2dArray,
	sampler: Sampler,
	uv: Vec2f,
	layer: int32,
	bias: float32,
): Vec4f {
	return textureSample(layerOf("textureSampleBias", texture, layer), sampler, uv);
}

export function textureSampleGrad(
	texture: Texture2dArray,
	sampler: Sampler,
	uv: Vec2f,
	layer: int32,
	ddx: Vec2f,
	ddy: Vec2f,
): Vec4f {
	return textureSample(layerOf("textureSampleGrad", texture, layer), sampler, uv);
}

export function textureSample(texture: TextureCube, sampler: Sampler, dir: Vec3f): Vec4f {
	const clamped: Sampler = { nearest: sampler.nearest, wrap: Wrap.Clamp };
	return textureSample(cubeFaceOf(texture, dir), clamped, cubeFaceUv(dir));
}

export function textureSampleLevel(
	texture: TextureCube,
	sampler: Sampler,
	dir: Vec3f,
	level: float32,
): Vec4f {
	return textureSample(texture, sampler, dir);
}

// WGSL's textureSample on a texture of one mip level, as void3d's are.
export function textureSample(texture: Texture2d, sampler: Sampler, uv: Vec2f): Vec4f {
	return sampleAt(texture, sampler, uv, { x: 0, y: 0 });
}

export function textureSample(
	texture: Texture2d,
	sampler: Sampler,
	uv: Vec2f,
	offset: Vec2i,
): Vec4f {
	return sampleAt(texture, sampler, uv, checkedOffset(offset));
}

export function textureSample(texture: Texture1d, sampler: Sampler, u: float32): Vec4f {
	return textureSample(rowOf(texture), sampler, { x: u, y: 0.5 });
}

export function textureSampleLevel(
	texture: Texture1d,
	sampler: Sampler,
	u: float32,
	level: float32,
): Vec4f {
	return textureSample(texture, sampler, u);
}

export function textureSample(texture: Texture3d, sampler: Sampler, uv: Vec3f): Vec4f {
	return sample3d(texture, sampler, uv, { x: 0, y: 0, z: 0 });
}

export function textureSample(
	texture: Texture3d,
	sampler: Sampler,
	uv: Vec3f,
	offset: Vec3i,
): Vec4f {
	return sample3d(texture, sampler, uv, offset);
}

export function textureSampleLevel(
	texture: Texture3d,
	sampler: Sampler,
	uv: Vec3f,
	level: float32,
): Vec4f {
	return textureSample(texture, sampler, uv);
}

// WGSL's textureSampleLevel on a depth texture takes an integer level and answers the depth
// itself, no comparison. A CPU depth texture has one level and a level past the last clamps to
// it (the Vulkan specification's "Level-of-Detail Operation"), so each samples the texels as
// textureSample does, read as the x of a color texture.
function depthColor(texels: float32[], first: int32, size: Vec2i): Texture2d {
	let colors: float32[] = [];
	for (let i = 0; i < size.x * size.y; i++) {
		colors.push(texels[first + i]);
		colors.push(0.0);
		colors.push(0.0);
		colors.push(0.0);
	}
	return { width: size.x, height: size.y, texels: colors };
}

export function textureSampleLevel(
	texture: TextureDepth2d,
	sampler: Sampler,
	uv: Vec2f,
	level: int32,
): float32 {
	const size: Vec2i = { x: texture.width, y: texture.height };
	return textureSample(depthColor(texture.texels, 0, size), sampler, uv).x;
}

export function textureSampleLevel(
	texture: TextureDepth2dArray,
	sampler: Sampler,
	uv: Vec2f,
	layer: int32,
	level: int32,
): float32 {
	checkedLayer("textureSampleLevel", layer, texture.layers);
	const size: Vec2i = { x: texture.width, y: texture.height };
	const colors = depthColor(texture.texels, layer * texture.width * texture.height, size);
	return textureSample(colors, sampler, uv).x;
}

export function textureSampleLevel(
	texture: TextureDepthCube,
	sampler: Sampler,
	dir: Vec3f,
	level: int32,
): float32 {
	const size: Vec2i = { x: texture.size, y: texture.size };
	const colors = depthColor(
		texture.texels, cubeFaceIndex(dir) * texture.size * texture.size, size);
	const clamped: Sampler = { nearest: sampler.nearest, wrap: Wrap.Clamp };
	return textureSample(colors, clamped, cubeFaceUv(dir)).x;
}

// WGSL's constant texel offset on every sampling builtin that takes one: the last argument,
// a vec2<i32> (vec3<i32> for a 3d texture) in [-8, 7], shifts the texels read, not the
// coordinate, so the filter and the wrap act on the shifted indices. A cube has no offset.
export function textureSample(
	texture: Texture2dArray,
	sampler: Sampler,
	uv: Vec2f,
	layer: int32,
	offset: Vec2i,
): Vec4f {
	return sampleAt(layerOf("textureSample", texture, layer), sampler, uv, checkedOffset(offset));
}

export function textureSampleLevel(
	texture: Texture2d,
	sampler: Sampler,
	uv: Vec2f,
	level: float32,
	offset: Vec2i,
): Vec4f {
	return sampleAt(texture, sampler, uv, checkedOffset(offset));
}

export function textureSampleLevel(
	texture: Texture2dArray,
	sampler: Sampler,
	uv: Vec2f,
	layer: int32,
	level: float32,
	offset: Vec2i,
): Vec4f {
	return sampleAt(layerOf("textureSampleLevel", texture, layer), sampler, uv,
		checkedOffset(offset));
}

export function textureSampleLevel(
	texture: Texture3d,
	sampler: Sampler,
	uv: Vec3f,
	level: float32,
	offset: Vec3i,
): Vec4f {
	return sample3d(texture, sampler, uv, offset);
}

export function textureSampleBias(
	texture: Texture2d,
	sampler: Sampler,
	uv: Vec2f,
	bias: float32,
	offset: Vec2i,
): Vec4f {
	return sampleAt(texture, sampler, uv, checkedOffset(offset));
}

export function textureSampleBias(
	texture: Texture2dArray,
	sampler: Sampler,
	uv: Vec2f,
	layer: int32,
	bias: float32,
	offset: Vec2i,
): Vec4f {
	return sampleAt(layerOf("textureSampleBias", texture, layer), sampler, uv,
		checkedOffset(offset));
}

export function textureSampleGrad(
	texture: Texture2d,
	sampler: Sampler,
	uv: Vec2f,
	ddx: Vec2f,
	ddy: Vec2f,
	offset: Vec2i,
): Vec4f {
	return sampleAt(texture, sampler, uv, checkedOffset(offset));
}

export function textureSampleGrad(
	texture: Texture2dArray,
	sampler: Sampler,
	uv: Vec2f,
	layer: int32,
	ddx: Vec2f,
	ddy: Vec2f,
	offset: Vec2i,
): Vec4f {
	return sampleAt(layerOf("textureSampleGrad", texture, layer), sampler, uv,
		checkedOffset(offset));
}

export function textureSampleLevel(
	texture: TextureDepth2d,
	sampler: Sampler,
	uv: Vec2f,
	level: int32,
	offset: Vec2i,
): float32 {
	const size: Vec2i = { x: texture.width, y: texture.height };
	return sampleAt(depthColor(texture.texels, 0, size), sampler, uv, checkedOffset(offset)).x;
}

export function textureSampleLevel(
	texture: TextureDepth2dArray,
	sampler: Sampler,
	uv: Vec2f,
	layer: int32,
	level: int32,
	offset: Vec2i,
): float32 {
	checkedLayer("textureSampleLevel", layer, texture.layers);
	const size: Vec2i = { x: texture.width, y: texture.height };
	const colors = depthColor(texture.texels, layer * texture.width * texture.height, size);
	return sampleAt(colors, sampler, uv, checkedOffset(offset)).x;
}
