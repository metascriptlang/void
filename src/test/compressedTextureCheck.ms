import { PixelFormat } from "../gpu/door";
import { blockImageBytes, textureBytes } from "../gpu/doorGpu.ms";
import { Feature, featureOn } from "../gpu/feature";
import {
	GPUSupportedFeatures, GPUTextureDescriptor, GPUTextureUsage, compressionFeature, featureBit,
} from "../webgpu/types.ms";
import { compressedTextureRefusal } from "../webgpu/validate.ms";
import "../webgpu/device.ms";

test "a compressed chain counts whole blocks at every level" {
	assert blockImageBytes(PixelFormat.Bc1, 8, 8, 1) == 32;
	assert blockImageBytes(PixelFormat.Bc1, 8, 8, 4) == 32 + 8 + 8 + 8;
	assert blockImageBytes(PixelFormat.Bc7, 8, 4, 2) == 32 + 16;
	assert blockImageBytes(PixelFormat.Astc4x4, 1024, 1024, 11) == 1398128;
	assert blockImageBytes(PixelFormat.Bc1, 1024, 1024, 9) == 699064 - 16;
	assert textureBytes("bc1-rgba-unorm", { width: 8, height: 8, depthOrArrayLayers: 2 }, 4) == 112;
}

test "a compressed image of part of a block, or of no such level count, has no size" {
	assert blockImageBytes(PixelFormat.Bc1, 6, 8, 1) == -1 && blockImageBytes(PixelFormat.Bc1, 8, 2, 1) == -1;
	assert blockImageBytes(PixelFormat.Bc1, 8, 8, 0) == -1 && blockImageBytes(PixelFormat.Bc1, 8, 8, 5) == -1;
}

test "a compressed texture is refused without its feature, off a block, and as anything but sampled" {
	const sampled: int32 = GPUTextureUsage.TEXTURE_BINDING as int32;
	let descriptor: GPUTextureDescriptor = {
		size: { width: 8, height: 4, depthOrArrayLayers: 1 }, format: "eac-rg11unorm", usage: sampled,
	};
	const etc2: GPUSupportedFeatures = { bits: featureBit("texture-compression-etc2") };
	assert compressedTextureRefusal(descriptor, etc2) == "";
	assert compressedTextureRefusal(descriptor, { bits: featureBit("texture-compression-bc") }) ==
		"texture format eac-rg11unorm needs the feature texture-compression-etc2, which this device does not have";
	descriptor.usage = sampled | (GPUTextureUsage.RENDER_ATTACHMENT as int32);
	assert compressedTextureRefusal(descriptor, etc2) == "a texture of eac-rg11unorm is 2d, single-sampled and only sampled and copied to";
	descriptor.usage = sampled;
	descriptor.size.width = 6;
	assert compressedTextureRefusal(descriptor, etc2) == "a texture of eac-rg11unorm, 6x4, is not whole 4x4 blocks";
	descriptor.format = "rgba8unorm";
	assert compressedTextureRefusal(descriptor, { bits: 0 }) == "";
	assert compressionFeature("bgra8unorm") == null && compressionFeature("astc-4x4-unorm") == "texture-compression-astc";
}

test "the phone feature needs ETC2 and ASTC both" {
	const etc2: GPUSupportedFeatures = { bits: featureBit("texture-compression-etc2") };
	const both: GPUSupportedFeatures = { bits: etc2.bits | featureBit("texture-compression-astc") };
	assert !featureOn(Feature.TextureCompressionEtc2Astc, {}, etc2) && featureOn(Feature.TextureCompressionEtc2Astc, {}, both);
	assert !featureOn(Feature.TextureCompressionBc, {}, both);
}

when (voidDummy) {
	import { Texture, TextureError, create, uploadBlocks } from "../gpu/texture";
	import { closeTestDevice, openTestDevice } from "./drawHelpers";

	test "uploadBlocks takes any count of levels up to the full chain, and refuses bytes that do not fit" {
		openTestDevice();
		defer closeTestDevice();
		for (let levels = 1; levels <= 4; levels++) {
			const bytes: uint8[] = new Array((levels + 3) * 8);
			assert Texture.create(8, 8, null).uploadBlocks(bytes, levels, PixelFormat.Bc1).ok;
			const wrong = Texture.create(8, 8, null).uploadBlocks(bytes, levels, PixelFormat.Bc3);
			assert !wrong.ok && wrong.error == TextureError.BadSize;
		}
	}
} else when (voidVulkan || (macos && !voidGlCore) || (windows && !voidGlCore)) {
	import { DrawContext, withUniformCapacity } from "../void3d/draw";
	import { closeTestDevice, openTestDevice } from "./drawHelpers";
	import { blockChainFailures, solidBlockFailures } from "./blockImages";

	test "each compressed format this device has is drawn in its block's colour, and the others are refused" {
		openTestDevice();
		defer closeTestDevice();
		let tested: int32 = 0;
		const failures = solidBlockFailures(DrawContext.withUniformCapacity(0), tested);
		assert failures.length == 0, failures.join("; ");
		assert tested >= 5, `${tested} formats drawn`;
		console.log(`compressed formats drawn: ${tested} of 10`);
	}

	test "each level of a BC1 chain is drawn from its own blocks, and a chain may stop early" {
		openTestDevice();
		defer closeTestDevice();
		const context = DrawContext.withUniformCapacity(0);
		for (const levels of [4, 2]) {
			const failures = blockChainFailures(context, levels);
			assert failures.length == 0, failures.join("; ");
		}
	}
}
