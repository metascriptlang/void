import { abs } from "./commonMath";
import { Vec2f, Vec3f, Vec4f } from "./floatVectors";
import { checkedLayer, loadTexel, sliceTexels, texelIndex, wrapped } from "./texels";
import { Sampler, Texture1d, Texture2d, Texture2dArray, Texture3d, TextureCube } from "./textures";
import { Vec2i, Vec3i } from "./vectors";

export function layerOf(op: string, texture: Texture2dArray, layer: int32): Texture2d {
	checkedLayer(op, layer, texture.layers);
	const size = texture.width * texture.height * 4;
	return {
		width: texture.width,
		height: texture.height,
		texels: sliceTexels(texture.texels, layer * size, size),
	};
}

// The face a direction reads and where on it, by the OpenGL specification's cube map table
// ("Cube Map Texture Selection"): the major axis picks the face, a tie going to x, then y.
export function cubeFaceIndex(dir: Vec3f): int32 {
	const ax = abs(dir.x);
	const ay = abs(dir.y);
	const az = abs(dir.z);
	return ax >= ay && ax >= az ? (dir.x >= 0.0 ? 0 : 1) :
		ay >= az ? (dir.y >= 0.0 ? 2 : 3) : (dir.z >= 0.0 ? 4 : 5);
}

export function cubeFaceOf(texture: TextureCube, dir: Vec3f): Texture2d {
	const face = cubeFaceIndex(dir);
	const size = texture.size * texture.size * 4;
	return {
		width: texture.size,
		height: texture.size,
		texels: sliceTexels(texture.texels, face * size, size),
	};
}

export function cubeFaceUv(dir: Vec3f): Vec2f {
	const ax = abs(dir.x);
	const ay = abs(dir.y);
	const az = abs(dir.z);
	let sc: float32 = 0.0;
	let tc: float32 = 0.0;
	let ma: float32 = 0.0;
	if (ax >= ay && ax >= az) {
		sc = dir.x >= 0.0 ? -dir.z : dir.z;
		tc = -dir.y;
		ma = ax;
	} else if (ay >= az) {
		sc = dir.x;
		tc = dir.y >= 0.0 ? dir.z : -dir.z;
		ma = ay;
	} else {
		sc = dir.z >= 0.0 ? dir.x : -dir.x;
		tc = -dir.y;
		ma = az;
	}
	if (!(ma > 0.0)) { unreachable("textureSample: a cube is sampled along a zero direction"); }
	return { x: (sc / ma + 1.0) * 0.5, y: (tc / ma + 1.0) * 0.5 };
}

export function texelAt(texture: Texture2d, x: int32, y: int32): Vec4f {
	return loadTexel(texture.texels, (y * texture.width + x) * 4);
}

function lerp(a: Vec4f, b: Vec4f, t: float32): Vec4f {
	return {
		x: a.x + (b.x - a.x) * t,
		y: a.y + (b.y - a.y) * t,
		z: a.z + (b.z - a.z) * t,
		w: a.w + (b.w - a.w) * t,
	};
}

// WGSL's texture offset is a constant in [-8, 7] added to the texel indices before they wrap
// (the Vulkan specification's "Texel Offset" and "Wrapping Operation").
export function checkedOffset(offset: Vec2i): Vec2i {
	if (offset.x < -8 || offset.x > 7 || offset.y < -8 || offset.y > 7) {
		unreachable("a texture offset is a constant in [-8, 7]");
	}
	return offset;
}

export function sampleAt(texture: Texture2d, sampler: Sampler, uv: Vec2f, offset: Vec2i): Vec4f {
	const width = texture.width;
	const height = texture.height;
	const wrap = sampler.wrap;
	if (sampler.nearest) {
		const x = wrapped(texelIndex(uv.x * (width as float32)) + offset.x, width, wrap);
		return texelAt(texture, x,
			wrapped(texelIndex(uv.y * (height as float32)) + offset.y, height, wrap));
	}
	const u: float32 = uv.x * (width as float32) - 0.5;
	const v: float32 = uv.y * (height as float32) - 0.5;
	const column = texelIndex(u);
	const row = texelIndex(v);
	const x0 = wrapped(column + offset.x, width, wrap);
	const x1 = wrapped(column + 1 + offset.x, width, wrap);
	const y0 = wrapped(row + offset.y, height, wrap);
	const y1 = wrapped(row + 1 + offset.y, height, wrap);
	const fractionU: float32 = u - (column as float32);
	const fractionV: float32 = v - (row as float32);
	const top = lerp(texelAt(texture, x0, y0), texelAt(texture, x1, y0), fractionU);
	const bottom = lerp(texelAt(texture, x0, y1), texelAt(texture, x1, y1), fractionU);
	return lerp(top, bottom, fractionV);
}

export function rowOf(texture: Texture1d): Texture2d {
	return { width: texture.width, height: 1, texels: texture.texels };
}

export function sliceOf(texture: Texture3d, z: int32): Texture2d {
	const size = texture.width * texture.height * 4;
	return {
		width: texture.width,
		height: texture.height,
		texels: sliceTexels(texture.texels, z * size, size),
	};
}

// Trilinear on a texture of one level: each of the two slices around the coordinate is sampled
// as textureSample, then the results mix by the coordinate's fraction between them.
export function sample3d(texture: Texture3d, sampler: Sampler, uv: Vec3f, offset: Vec3i): Vec4f {
	const depth = texture.depth;
	const flat: Vec2f = { x: uv.x, y: uv.y };
	const plane: Vec2i = checkedOffset({ x: offset.x, y: offset.y });
	if (offset.z < -8 || offset.z > 7) { unreachable("a texture offset is a constant in [-8, 7]"); }
	if (sampler.nearest) {
		const z = wrapped(texelIndex(uv.z * (depth as float32)) + offset.z, depth, sampler.wrap);
		return sampleAt(sliceOf(texture, z), sampler, flat, plane);
	}
	const w: float32 = uv.z * (depth as float32) - 0.5;
	const slice = texelIndex(w);
	const z0 = wrapped(slice + offset.z, depth, sampler.wrap);
	const z1 = wrapped(slice + 1 + offset.z, depth, sampler.wrap);
	return lerp(sampleAt(sliceOf(texture, z0), sampler, flat, plane),
		sampleAt(sliceOf(texture, z1), sampler, flat, plane), w - (slice as float32));
}
