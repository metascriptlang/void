import { Compare, Wrap } from "../../gpu/state";

export struct Texture2d {
	width: int32;
	height: int32;
	texels: float32[];
}

// The sampler a void3d texture is drawn with (src/gpu/doorGpu.ms doorMakeSampler): one filter for
// magnifying and minifying, one wrap for both axes, no mip levels.
export struct Sampler {
	nearest: boolean;
	wrap: Wrap;
}

// WGSL's texture_storage_2d: a compute entry writes it texel by texel (textureStore). Its texel
// format is the binding's @format, so on the CPU it holds four floats per texel like Texture2d.
export struct StorageTexture2d {
	width: int32;
	height: int32;
	texels: float32[];
}

// WGSL's texture_storage_2d_array: textureStore and textureLoad name the layer as an operand of
// its own, after the texel coordinate. Its texels run layer by layer, four floats a texel.
export struct StorageTexture2dArray {
	width: int32;
	height: int32;
	layers: int32;
	texels: float32[];
}

// WGSL's texture_storage_3d: its texels run slice by slice, four floats a texel.
export struct StorageTexture3d {
	width: int32;
	height: int32;
	depth: int32;
	texels: float32[];
}

// WGSL's texture_storage_1d: one row of texels addressed by a scalar, four floats a texel.
export struct StorageTexture1d {
	width: int32;
	texels: float32[];
}

// WGSL's texture_storage_2d of a uint format (r32uint, rgba16uint, ...): its texel is a
// vec4<u32>, so the texels are four uint32 each and textureLoad and textureStore take a Vec4u.
export struct StorageTexture2dU32 {
	width: int32;
	height: int32;
	texels: uint32[];
}

export struct StorageTexture2dArrayU32 {
	width: int32;
	height: int32;
	layers: int32;
	texels: uint32[];
}

export struct StorageTexture3dU32 {
	width: int32;
	height: int32;
	depth: int32;
	texels: uint32[];
}

// WGSL's texture_storage_2d of a sint format (r32sint, rgba16sint, ...): its texel is a
// vec4<i32>, so the texels are four int32 each and textureLoad and textureStore take a Vec4i.
export struct StorageTexture2dI32 {
	width: int32;
	height: int32;
	texels: int32[];
}

export struct StorageTexture2dArrayI32 {
	width: int32;
	height: int32;
	layers: int32;
	texels: int32[];
}

export struct StorageTexture3dI32 {
	width: int32;
	height: int32;
	depth: int32;
	texels: int32[];
}

// WGSL's texture_2d<u32>: four uint32 a texel, fetched, never filtered.
export struct Texture2dU32 {
	width: int32;
	height: int32;
	texels: uint32[];
}

// WGSL's texture_2d_array<u32>: layers of one size, four uint32s a texel, fetched, never filtered.
export struct Texture2dArrayU32 {
	width: int32;
	height: int32;
	layers: int32;
	texels: uint32[];
}

// WGSL's texture_3d<u32>: slices of one size, four uint32s a texel, fetched, never filtered.
export struct Texture3dU32 {
	width: int32;
	height: int32;
	depth: int32;
	texels: uint32[];
}

// WGSL's texture_2d_array<f32>: layers of one size, one picked by its index.
export struct Texture2dArray {
	width: int32;
	height: int32;
	layers: int32;
	texels: float32[];
}

// WGSL's texture_cube<f32>: six square faces in the order +X, -X, +Y, -Y, +Z, -Z.
export struct TextureCube {
	size: int32;
	texels: float32[];
}

// WGSL's texture_2d<i32>: four int32 a texel, fetched, never filtered.
export struct Texture2dI32 {
	width: int32;
	height: int32;
	texels: int32[];
}

// WGSL's texture_2d_array<i32>: layers of one size, four int32s a texel, fetched, never filtered.
export struct Texture2dArrayI32 {
	width: int32;
	height: int32;
	layers: int32;
	texels: int32[];
}

// WGSL's texture_3d<i32>: slices of one size, four int32s a texel, fetched, never filtered.
export struct Texture3dI32 {
	width: int32;
	height: int32;
	depth: int32;
	texels: int32[];
}

// WGSL's texture_multisampled_2d<f32>: `samples` images of one size, four floats a texel, the
// sample of a texel at `((sample * height + y) * width + x) * 4`. It is fetched, never filtered.
export struct TextureMultisampled2d {
	width: int32;
	height: int32;
	samples: int32;
	texels: float32[];
}

// WGSL's texture_1d<f32>: one row of texels addressed by a scalar, four floats a texel. WGSL gives
// it textureSample and textureSampleLevel only, never a bias, derivatives or an offset, and it has
// one mip level, so a sample is the 2D sample of a one-texel-high texture at the middle of its row.
export struct Texture1d {
	width: int32;
	texels: float32[];
}

// WGSL's texture_3d<f32>: slices of one size, four floats a texel.
export struct Texture3d {
	width: int32;
	height: int32;
	depth: int32;
	texels: float32[];
}

// WGSL's sampler_comparison: Sampler's filter and wrap, and the function a depth texel is
// compared with, as the Vulkan specification's "Depth Compare Operation" (reference OP texel).
export struct SamplerComparison {
	nearest: boolean;
	wrap: Wrap;
	compare: Compare;
}

// WGSL's texture_depth_2d, texture_depth_2d_array and texture_depth_cube: one float32 a texel.
export struct TextureDepth2d {
	width: int32;
	height: int32;
	texels: float32[];
}

export struct TextureDepth2dArray {
	width: int32;
	height: int32;
	layers: int32;
	texels: float32[];
}

export struct TextureDepthCube {
	size: int32;
	texels: float32[];
}
