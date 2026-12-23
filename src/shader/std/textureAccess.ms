import { Vec4f } from "./floatVectors";
import { checkedLayer, loadTexel, storeTexel, texelFirst } from "./texels";
import { layerOf, rowOf, sliceOf, texelAt } from "./textureFilter";
import {
	StorageTexture1d,
	StorageTexture2d,
	StorageTexture2dArray,
	StorageTexture2dArrayI32,
	StorageTexture2dArrayU32,
	StorageTexture2dI32,
	StorageTexture2dU32,
	StorageTexture3d,
	StorageTexture3dI32,
	StorageTexture3dU32,
	Texture1d,
	Texture2d,
	Texture2dArray,
	Texture2dArrayI32,
	Texture2dArrayU32,
	Texture2dI32,
	Texture2dU32,
	Texture3d,
	Texture3dI32,
	Texture3dU32,
	TextureMultisampled2d,
} from "./textures";
import { Vec2i, Vec3i, Vec4i, Vec4u } from "./vectors";

export function textureDimensions(texture: StorageTexture2d): Vec2i {
	return { x: texture.width, y: texture.height };
}

export function textureStore(texture: StorageTexture2d, at: Vec2i, value: Vec4f): void {
	const first = texelFirst("textureStore", texture.width, texture.height, 1, at.x, at.y, 0);
	storeTexel(texture.texels, first, value);
}

export function textureLoad(texture: StorageTexture2d, at: Vec2i): Vec4f {
	const first = texelFirst("textureLoad", texture.width, texture.height, 1, at.x, at.y, 0);
	return loadTexel(texture.texels, first);
}

export function textureDimensions(texture: StorageTexture2dArray): Vec2i {
	return { x: texture.width, y: texture.height };
}

export function textureStore(
	texture: StorageTexture2dArray,
	at: Vec2i,
	layer: int32,
	value: Vec4f,
): void {
	const first = texelFirst(
		"textureStore", texture.width, texture.height, texture.layers, at.x, at.y, layer);
	storeTexel(texture.texels, first, value);
}

export function textureLoad(texture: StorageTexture2dArray, at: Vec2i, layer: int32): Vec4f {
	const first = texelFirst(
		"textureLoad", texture.width, texture.height, texture.layers, at.x, at.y, layer);
	return loadTexel(texture.texels, first);
}

export function textureDimensions(texture: StorageTexture3d): Vec3i {
	return { x: texture.width, y: texture.height, z: texture.depth };
}

export function textureStore(texture: StorageTexture3d, at: Vec3i, value: Vec4f): void {
	const first = texelFirst(
		"textureStore", texture.width, texture.height, texture.depth, at.x, at.y, at.z);
	storeTexel(texture.texels, first, value);
}

export function textureLoad(texture: StorageTexture3d, at: Vec3i): Vec4f {
	const first = texelFirst(
		"textureLoad", texture.width, texture.height, texture.depth, at.x, at.y, at.z);
	return loadTexel(texture.texels, first);
}

export function textureDimensions(texture: StorageTexture1d): int32 {
	return texture.width;
}

export function textureStore(texture: StorageTexture1d, at: int32, value: Vec4f): void {
	const first = texelFirst("textureStore", texture.width, 1, 1, at, 0, 0);
	storeTexel(texture.texels, first, value);
}

export function textureLoad(texture: StorageTexture1d, at: int32): Vec4f {
	const first = texelFirst("textureLoad", texture.width, 1, 1, at, 0, 0);
	return loadTexel(texture.texels, first);
}

export function textureDimensions(texture: StorageTexture2dU32): Vec2i {
	return { x: texture.width, y: texture.height };
}

export function textureStore(texture: StorageTexture2dU32, at: Vec2i, value: Vec4u): void {
	const first = texelFirst("textureStore", texture.width, texture.height, 1, at.x, at.y, 0);
	storeTexel(texture.texels, first, value);
}

export function textureLoad(texture: StorageTexture2dU32, at: Vec2i): Vec4u {
	const first = texelFirst("textureLoad", texture.width, texture.height, 1, at.x, at.y, 0);
	return loadTexel(texture.texels, first);
}

export function textureDimensions(texture: StorageTexture2dArrayU32): Vec2i {
	return { x: texture.width, y: texture.height };
}

export function textureStore(
	texture: StorageTexture2dArrayU32,
	at: Vec2i,
	layer: int32,
	value: Vec4u,
): void {
	const first = texelFirst(
		"textureStore", texture.width, texture.height, texture.layers, at.x, at.y, layer);
	storeTexel(texture.texels, first, value);
}

export function textureLoad(texture: StorageTexture2dArrayU32, at: Vec2i, layer: int32): Vec4u {
	const first = texelFirst(
		"textureLoad", texture.width, texture.height, texture.layers, at.x, at.y, layer);
	return loadTexel(texture.texels, first);
}

export function textureDimensions(texture: StorageTexture3dU32): Vec3i {
	return { x: texture.width, y: texture.height, z: texture.depth };
}

export function textureStore(texture: StorageTexture3dU32, at: Vec3i, value: Vec4u): void {
	const first = texelFirst(
		"textureStore", texture.width, texture.height, texture.depth, at.x, at.y, at.z);
	storeTexel(texture.texels, first, value);
}

export function textureLoad(texture: StorageTexture3dU32, at: Vec3i): Vec4u {
	const first = texelFirst(
		"textureLoad", texture.width, texture.height, texture.depth, at.x, at.y, at.z);
	return loadTexel(texture.texels, first);
}

export function textureDimensions(texture: StorageTexture2dI32): Vec2i {
	return { x: texture.width, y: texture.height };
}

export function textureStore(texture: StorageTexture2dI32, at: Vec2i, value: Vec4i): void {
	const first = texelFirst("textureStore", texture.width, texture.height, 1, at.x, at.y, 0);
	storeTexel(texture.texels, first, value);
}

export function textureLoad(texture: StorageTexture2dI32, at: Vec2i): Vec4i {
	const first = texelFirst("textureLoad", texture.width, texture.height, 1, at.x, at.y, 0);
	return loadTexel(texture.texels, first);
}

export function textureDimensions(texture: StorageTexture2dArrayI32): Vec2i {
	return { x: texture.width, y: texture.height };
}

export function textureStore(
	texture: StorageTexture2dArrayI32,
	at: Vec2i,
	layer: int32,
	value: Vec4i,
): void {
	const first = texelFirst(
		"textureStore", texture.width, texture.height, texture.layers, at.x, at.y, layer);
	storeTexel(texture.texels, first, value);
}

export function textureLoad(texture: StorageTexture2dArrayI32, at: Vec2i, layer: int32): Vec4i {
	const first = texelFirst(
		"textureLoad", texture.width, texture.height, texture.layers, at.x, at.y, layer);
	return loadTexel(texture.texels, first);
}

export function textureDimensions(texture: StorageTexture3dI32): Vec3i {
	return { x: texture.width, y: texture.height, z: texture.depth };
}

export function textureStore(texture: StorageTexture3dI32, at: Vec3i, value: Vec4i): void {
	const first = texelFirst(
		"textureStore", texture.width, texture.height, texture.depth, at.x, at.y, at.z);
	storeTexel(texture.texels, first, value);
}

export function textureLoad(texture: StorageTexture3dI32, at: Vec3i): Vec4i {
	const first = texelFirst(
		"textureLoad", texture.width, texture.height, texture.depth, at.x, at.y, at.z);
	return loadTexel(texture.texels, first);
}

function insideTexture(width: int32, height: int32, at: Vec2i): boolean {
	return at.x >= 0 && at.y >= 0 && at.x < width && at.y < height;
}

// The size is signed, as the texel coordinate it bounds is (docs/VOCABULARY.md, "A name brings
// its meaning").
export function textureDimensions(texture: Texture2d, level: int32): Vec2i {
	if (level != 0) { unreachable("textureDimensions: the CPU texture has no mip levels"); }
	return { x: texture.width, y: texture.height };
}

export function textureLoad(texture: Texture2d, at: Vec2i, level: int32): Vec4f {
	if (level != 0) { unreachable("textureLoad: the CPU texture has no mip levels"); }
	if (!insideTexture(texture.width, texture.height, at)) {
		unreachable("textureLoad: the texel is outside the texture");
	}
	return texelAt(texture, at.x, at.y);
}

export function textureLoad(texture: Texture2dU32, at: Vec2i, level: int32): Vec4u {
	if (level != 0) { unreachable("textureLoad: the CPU texture has no mip levels"); }
	const first = texelFirst("textureLoad", texture.width, texture.height, 1, at.x, at.y, 0);
	return loadTexel(texture.texels, first);
}

export function textureLoad(
	texture: Texture2dArrayU32,
	at: Vec2i,
	layer: int32,
	level: int32,
): Vec4u {
	if (level != 0) { unreachable("textureLoad: the CPU texture has no mip levels"); }
	checkedLayer("textureLoad", layer, texture.layers);
	const first = texelFirst(
		"textureLoad", texture.width, texture.height, texture.layers, at.x, at.y, layer);
	return loadTexel(texture.texels, first);
}

export function textureLoad(texture: Texture3dU32, at: Vec3i, level: int32): Vec4u {
	if (level != 0) { unreachable("textureLoad: the CPU texture has no mip levels"); }
	const first = texelFirst(
		"textureLoad", texture.width, texture.height, texture.depth, at.x, at.y, at.z);
	return loadTexel(texture.texels, first);
}

export function textureLoad(
	texture: Texture2dArray,
	at: Vec2i,
	layer: int32,
	level: int32,
): Vec4f {
	return textureLoad(layerOf("textureLoad", texture, layer), at, level);
}

export function textureLoad(texture: Texture2dI32, at: Vec2i, level: int32): Vec4i {
	if (level != 0) { unreachable("textureLoad: the CPU texture has no mip levels"); }
	const first = texelFirst("textureLoad", texture.width, texture.height, 1, at.x, at.y, 0);
	return loadTexel(texture.texels, first);
}

export function textureLoad(
	texture: Texture2dArrayI32,
	at: Vec2i,
	layer: int32,
	level: int32,
): Vec4i {
	if (level != 0) { unreachable("textureLoad: the CPU texture has no mip levels"); }
	checkedLayer("textureLoad", layer, texture.layers);
	const first = texelFirst(
		"textureLoad", texture.width, texture.height, texture.layers, at.x, at.y, layer);
	return loadTexel(texture.texels, first);
}

export function textureLoad(texture: Texture3dI32, at: Vec3i, level: int32): Vec4i {
	if (level != 0) { unreachable("textureLoad: the CPU texture has no mip levels"); }
	const first = texelFirst(
		"textureLoad", texture.width, texture.height, texture.depth, at.x, at.y, at.z);
	return loadTexel(texture.texels, first);
}

export function textureDimensions(texture: TextureMultisampled2d): Vec2i {
	return { x: texture.width, y: texture.height };
}

export function textureNumSamples(texture: TextureMultisampled2d): int32 {
	return texture.samples;
}

export function textureLoad(
	texture: TextureMultisampled2d,
	at: Vec2i,
	sampleIndex: int32,
): Vec4f {
	if (sampleIndex < 0 || sampleIndex >= texture.samples) {
		unreachable("textureLoad: the sample is outside the texture");
	}
	const first = texelFirst(
		"textureLoad", texture.width, texture.height, texture.samples, at.x, at.y, sampleIndex);
	return loadTexel(texture.texels, first);
}

export function textureDimensions(texture: Texture1d, level: int32): int32 {
	if (level != 0) { unreachable("textureDimensions: the CPU texture has no mip levels"); }
	return texture.width;
}

export function textureLoad(texture: Texture1d, at: int32, level: int32): Vec4f {
	return textureLoad(rowOf(texture), { x: at, y: 0 }, level);
}

export function textureDimensions(texture: Texture3d, level: int32): Vec3i {
	if (level != 0) { unreachable("textureDimensions: the CPU texture has no mip levels"); }
	return { x: texture.width, y: texture.height, z: texture.depth };
}

export function textureLoad(texture: Texture3d, at: Vec3i, level: int32): Vec4f {
	if (level != 0) { unreachable("textureLoad: the CPU texture has no mip levels"); }
	if (at.z < 0 || at.z >= texture.depth ||
		!insideTexture(texture.width, texture.height, { x: at.x, y: at.y })) {
		unreachable("textureLoad: the texel is outside the texture");
	}
	return texelAt(sliceOf(texture, at.z), at.x, at.y);
}
