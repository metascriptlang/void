import { GPUTextureViewDescriptor } from "../types/descriptors.ms";
import { GPUTextureViewDimension } from "../types/names.ms";
import { refuse } from "../types/stop.ms";

export function viewMipsRefusal(
	id: uint32,
	mipLevels: int32,
	baseMip: int32,
	mipCount: int32,
): string {
	if (baseMip < 0 || mipCount < 1 || baseMip + mipCount > mipLevels) {
		return `view mips ${baseMip}+${mipCount} overrun GPUTexture ${id}, which has ` +
			`${mipLevels} mips`;
	}
	return "";
}

// A 3d view spans the whole volume slice stack, so it names no layer range.
export function view3dRefusal(baseLayer: int32, layerCount: int32): string {
	return baseLayer != 0 || layerCount > 1
		? "a 3d view takes no baseArrayLayer or arrayLayerCount"
		: "";
}

// `layerCount` is resolved (a 0 count already means the rest of the layers).
export function viewLayersRefusal(
	id: uint32,
	layers: int32,
	baseLayer: int32,
	layerCount: int32,
): string {
	if (baseLayer < 0 || layerCount < 1 || baseLayer + layerCount > layers) {
		return `view layers ${baseLayer}+${layerCount} overrun GPUTexture ${id}, which has ` +
			`${layers} layers`;
	}
	return "";
}

// `cubeCapable` is the texture's own square, TEXTURE_BINDING, multiple-of-6 test made at creation.
export function cubeViewRefusal(
	id: uint32,
	cubeCapable: boolean,
	baseLayer: int32,
	layerCount: int32,
): string {
	if (!cubeCapable) {
		return `a cube view needs GPUTexture ${id} created square, with TEXTURE_BINDING and a ` +
			"depthOrArrayLayers multiple of 6";
	}
	if (layerCount % 6 != 0 || baseLayer % 6 != 0) {
		return "a cube view takes whole cubes: baseArrayLayer and arrayLayerCount multiples of 6";
	}
	return "";
}

export function checkedViewMips(
	id: uint32,
	mipLevels: int32,
	baseMip: int32,
	mipCount: int32,
): void {
	refuse(viewMipsRefusal(id, mipLevels, baseMip, mipCount));
}
export function checkedView3d(baseLayer: int32, layerCount: int32): void {
	refuse(view3dRefusal(baseLayer, layerCount));
}
export function checkedViewLayers(
	id: uint32,
	layers: int32,
	baseLayer: int32,
	layerCount: int32,
): void {
	refuse(viewLayersRefusal(id, layers, baseLayer, layerCount));
}
export function checkedCubeView(
	id: uint32,
	cubeCapable: boolean,
	baseLayer: int32,
	layerCount: int32,
): void {
	refuse(cubeViewRefusal(id, cubeCapable, baseLayer, layerCount));
}

// A view without a dimension takes its texture's; a 3d view needs a 3d texture and no other does.
export function resolvedViewDimension(
	dimension: GPUTextureViewDimension | null,
	volume: boolean,
	layers: int32,
): GPUTextureViewDimension {
	if (dimension != null) { return dimension; }
	return volume ? "3d" : (layers > 1 ? "2d-array" : "2d");
}

export function viewDimensionRefusal(name: string, volume: boolean, texture: uint32): string {
	if ((name == "3d") != volume) {
		return `GPUTextureViewDescriptor.dimension '${name}' does not match the ` +
			`${volume ? "3d" : "2d"} GPUTexture ${texture}`;
	}
	return "";
}

export function checkedViewDimension(
	dimension: GPUTextureViewDimension | null,
	volume: boolean,
	layers: int32,
	texture: uint32,
): GPUTextureViewDimension {
	const name = resolvedViewDimension(dimension, volume, layers);
	refuse(viewDimensionRefusal(name, volume, texture));
	return name;
}

export struct ViewRange {
	dimension: GPUTextureViewDimension;
	baseMip: int32;
	mipCount: int32;
	baseLayer: int32;
	layerCount: int32;
}

// A count of 0 is the rest of the texture; a 2d view is one layer, a cube six, a 3d view the whole
// volume.
export function resolvedViewRange(
	descriptor: GPUTextureViewDescriptor,
	mipLevels: int32,
	layers: int32,
	volume: boolean,
): ViewRange {
	const dimension = resolvedViewDimension(descriptor.dimension, volume, layers);
	const baseMip = descriptor.baseMipLevel;
	const mipCount = descriptor.mipLevelCount == 0 ? mipLevels - baseMip : descriptor.mipLevelCount;
	const layerCount = match (dimension) {
		"2d" | "3d" => 1,
		"cube" => 6,
		_ => descriptor.arrayLayerCount == 0
			? layers - descriptor.baseArrayLayer
			: descriptor.arrayLayerCount,
	};
	const baseLayer = dimension == "3d" ? 0 : descriptor.baseArrayLayer;
	return {
		dimension: dimension,
		baseMip: baseMip,
		mipCount: mipCount,
		baseLayer: baseLayer,
		layerCount: layerCount,
	};
}

// sokol _sg_validate_view_desc (sokol_gfx.h:24606), in its order: mips, dimension, layers, cube.
export function viewRangeRefusal(
	descriptor: GPUTextureViewDescriptor,
	range: ViewRange,
	texture: uint32,
	mipLevels: int32,
	layers: int32,
	volume: boolean,
	cube: boolean,
): string {
	const mips = viewMipsRefusal(texture, mipLevels, range.baseMip, range.mipCount);
	if (mips != "") { return mips; }
	const dimension = viewDimensionRefusal(range.dimension, volume, texture);
	if (dimension != "") { return dimension; }
	if (range.dimension == "3d") {
		return view3dRefusal(descriptor.baseArrayLayer, descriptor.arrayLayerCount);
	}
	const span = viewLayersRefusal(texture, layers, range.baseLayer, range.layerCount);
	if (span != "" || (range.dimension != "cube" && range.dimension != "cube-array")) {
		return span;
	}
	return cubeViewRefusal(texture, cube, range.baseLayer, range.layerCount);
}

export function checkedViewRange(
	descriptor: GPUTextureViewDescriptor,
	texture: uint32,
	mipLevels: int32,
	layers: int32,
	volume: boolean,
	cube: boolean,
): ViewRange {
	const range = resolvedViewRange(descriptor, mipLevels, layers, volume);
	refuse(viewRangeRefusal(descriptor, range, texture, mipLevels, layers, volume, cube));
	return range;
}
