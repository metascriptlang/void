import { dx12TextureSrv, dx12TextureUav } from "../d3d12.h";
import { FrameRing, NativeError, checked, stop } from "../frame.ms";
import { Resources } from "../resources.ms";
import { GPUTextureUsage } from "../../types.ms";
import { ViewRecord, put, slotOf, textureRecords, vacate } from "../../pool.ms";
import { handleAt } from "./heap.ms";
import { Descriptors, NO_DESCRIPTOR, ViewNative, allocateView, retireView } from "./state.ms";

export const VIEW_2D: int32 = 0;
const VIEW_2D_ARRAY: int32 = 1;
const VIEW_CUBE: int32 = 2;
const VIEW_CUBE_ARRAY: int32 = 3;
const VIEW_3D: int32 = 4;

@inline function has(flags: int32, flag: int32): boolean { return (flags & flag) != 0; }

function viewDimensionOf(name: string): int32 {
	return match (name) {
		"2d" => VIEW_2D,
		"2d-array" => VIEW_2D_ARRAY,
		"cube" => VIEW_CUBE,
		"cube-array" => VIEW_CUBE_ARRAY,
		"3d" => VIEW_3D,
		_ => stopOnView(name),
	};
}

@noinline function stopOnView(name: string): int32 {
	stop(`GPUTextureViewDescriptor.dimension '${name}' is not supported`);
}

export function createView(ref d: Descriptors, ref r: Resources, view: ViewRecord): Result<void, NativeError> {
	const t = textureRecords.slotIndex(view.texture);
	const texture = textureRecords.slots[t];
	const info = r.textures[t].info;
	let dimension = viewDimensionOf(view.dimension);
	if (dimension == VIEW_CUBE && view.baseLayer != 0) { dimension = VIEW_CUBE_ARRAY; }
	let native: ViewNative = {
		shaderResource: NO_DESCRIPTOR,
		unordered: NO_DESCRIPTOR,
		texture: view.texture,
		range: texture.volume
			? { baseMip: view.baseMip, mips: view.mipCount, baseLayer: 0, layers: 1 }
			: { baseMip: view.baseMip, mips: view.mipCount, baseLayer: view.baseLayer, layers: view.layerCount },
	};
	if (has(texture.usage, GPUTextureUsage.TEXTURE_BINDING as int32)) {
		const sampled = dimension == VIEW_2D && view.baseLayer > 0 ? VIEW_2D_ARRAY : dimension;
		native.shaderResource = try allocateView(d);
		try checked(dx12TextureSrv(
			d.device,
			r.textures[t].native,
			info.shaderResource,
			sampled,
			texture.sampleCount > 1 ? 1 : 0,
			view.baseMip as uint32,
			view.mipCount as uint32,
			view.baseLayer as uint32,
			view.layerCount as uint32,
			handleAt(d.views, native.shaderResource),
		));
	}
	if (has(texture.usage, GPUTextureUsage.STORAGE_BINDING as int32) && view.mipCount == 1) {
		const unordered = texture.volume ? VIEW_3D : (texture.layers > 1 ? VIEW_2D_ARRAY : VIEW_2D);
		native.unordered = try allocateView(d);
		try checked(dx12TextureUav(
			d.device,
			r.textures[t].native,
			info.renderTarget,
			unordered,
			view.baseMip as uint32,
			view.baseLayer as uint32,
			view.layerCount as uint32,
			handleAt(d.views, native.unordered),
		));
	}
	put(d.viewNatives, view.id, native);
	return Result.ok(null);
}

export function destroyView(ref d: Descriptors, ref ring: FrameRing, id: uint32): void {
	const native = d.viewNatives[slotOf(id)];
	retireView(d, ring, native.shaderResource);
	retireView(d, ring, native.unordered);
	vacate(d.viewNatives, id);
}
