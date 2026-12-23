import { GPUTextureUsage } from "../types/constants.ms";
import { GPUColorTargetState, GPUShaderBinding } from "../types/descriptors.ms";
import { GPUSupportedFeatures, has } from "../types/deviceInfo.ms";
import { hasFlag } from "../types/flags.ms";
import { GPUTextureFormat } from "../types/names.ms";
import { BindingKind } from "../types/nativeTables.ms";
import { TextureRecord } from "../pool/records.ms";

const MAX_UNIFORM_WGSL_BINDING = 16;
const MAX_RESOURCE_WGSL_BINDING = 128;

export function wgslBindingRefusal(binding: GPUShaderBinding, kind: BindingKind): string {
	const limit = kind == BindingKind.Uniform
		? MAX_UNIFORM_WGSL_BINDING
		: MAX_RESOURCE_WGSL_BINDING;
	if (binding.binding < 0 || binding.binding >= limit) {
		return `shader binding ${binding.binding} is outside the WGSL group ${binding.group} ` +
			`range 0..${limit - 1}`;
	}
	const dimension: string = binding.viewDimension ?? "";
	if (kind == BindingKind.StorageTexture && (dimension == "cube" || dimension == "cube-array")) {
		return `shader binding ${binding.binding} is a storage texture with a cube ` +
			"viewDimension, which WebGPU does not allow";
	}
	return "";
}

function storageCapable(format: string, features: GPUSupportedFeatures): boolean {
	return match (format) {
		"bgra8unorm" => features.has("bgra8unorm-storage"),
		"rgba8unorm" | "rgba8uint" | "rgba8sint" | "rgba16uint" | "rgba16float" => true,
		"r32uint" | "r32float" | "rg32float" | "rgba32float" => true,
		_ => false,
	};
}

export function storageFormatRefusal(
	format: GPUTextureFormat,
	member: string,
	features: GPUSupportedFeatures,
): string {
	if (storageCapable(format, features)) { return ""; }
	return `${member} '${format}' is not a WebGPU storage texture format (bgra8unorm needs the ` +
		"device feature bgra8unorm-storage)";
}

export function textureUsageRefusal(
	texture: TextureRecord,
	features: GPUSupportedFeatures,
): string {
	const storage = hasFlag(texture.usage, GPUTextureUsage.STORAGE_BINDING as int32);
	if (texture.sampleCount > 1 && storage) {
		return "a multisampled texture cannot be STORAGE_BINDING";
	}
	const rendered = hasFlag(texture.usage, GPUTextureUsage.RENDER_ATTACHMENT as int32);
	const needsFeature = rendered && texture.format == "rg11b10ufloat";
	if (needsFeature && !features.has("rg11b10ufloat-renderable")) {
		return "rg11b10ufloat as RENDER_ATTACHMENT needs the device feature " +
			"rg11b10ufloat-renderable, which this device was not created with";
	}
	return "";
}

export function float32BlendRefusal(
	target: GPUColorTargetState,
	index: int32,
	features: GPUSupportedFeatures,
): string {
	const format: string = target.format ?? "";
	const float32 = format == "r32float" || format == "rg32float" || format == "rgba32float";
	if (!float32 || !target.blendEnabled || features.has("float32-blendable")) { return ""; }
	return `fragment.targets[${index}] blends a ${format} target, which needs the device ` +
		"feature float32-blendable";
}

export function bufferCopyOffsetRefusal(offset: int64, member: string): string {
	return offset % 4 == 0 ? "" : `${member}.offset ${offset} is not a multiple of 4`;
}
