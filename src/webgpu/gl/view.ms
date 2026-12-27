import {
	GPUBindGroupEntry,
	GPUTextureView,
	GPUTextureViewDescriptor,
	GPUTextureViewDimension,
} from "../types.ms";
import {
	TextureRecord,
	ViewRecord,
	put,
	slotIndex,
	textureRecords,
	vacate,
	viewRecords,
} from "../pool.ms";
import { forgetTargetsOf } from "./completeTargets";
import {
	GL_TEXTURE_2D,
	GL_TEXTURE_2D_ARRAY,
	GL_TEXTURE_2D_MULTISAMPLE,
	GL_TEXTURE_3D,
	GL_TEXTURE_CUBE_MAP,
} from "./constants";
import { stop, stopOnMember } from "./stop";
import { textures } from "./texture";
import { oglDeleteFramebuffer } from "./glCalls";

export enum ViewDimension {
	TwoD,
	TwoDArray,
	Cube,
	ThreeD,
}

struct ViewSlot {
	resolveFramebuffer: uint32;
	dimension: ViewDimension;
}

export let views: Vec<ViewSlot> = [{}];

function viewDimensionName(dimension: ViewDimension): string {
	return match (dimension) {
		ViewDimension.TwoD => "2d",
		ViewDimension.TwoDArray => "2d-array",
		ViewDimension.Cube => "cube",
		ViewDimension.ThreeD => "3d",
	};
}

function viewDimensionOf(name: GPUTextureViewDimension): ViewDimension {
	return match (name) {
		"2d" => ViewDimension.TwoD,
		"2d-array" => ViewDimension.TwoDArray,
		"cube" => ViewDimension.Cube,
		"3d" => ViewDimension.ThreeD,
		"cube-array" => stopOnMember("GPUTextureViewDescriptor.dimension", name),
	};
}

export function createView(view: ViewRecord, descriptor: GPUTextureViewDescriptor): void {
	const t = textureRecords.slotIndex(view.texture);
	const dimension = viewDimensionOf(view.dimension);
	if (dimension == ViewDimension.Cube && !textures[t].cubeMap) {
		stop(
			`a cube view needs GPUTexture ${textureRecords.slots[t].id} created square with ` +
				"exactly 6 layers and TEXTURE_BINDING: gl makes it a cube map",
		);
	}
	put(views, view.id, {
		resolveFramebuffer: 0,
		dimension: dimension,
	});
}

export function destroyView(view: GPUTextureView): void {
	const index = viewRecords.slotIndex(view.id);
	forgetTargetsOf(view.id);
	oglDeleteFramebuffer(views[index].resolveFramebuffer);
	vacate(views, view.id);
}

function coversLayers(this view: ViewRecord, texture: TextureRecord): boolean {
	return view.baseLayer == 0 && view.layerCount == texture.layers;
}

@noinline export function checkSampledView(binding: int32, v: int32): void {
	const t = textureRecords.slotIndex(viewRecords.slots[v].texture);
	const target = textures[t].target;
	const dimension = views[v].dimension;
	const whole = viewRecords.slots[v].coversLayers(textureRecords.slots[t]);
	if (target == GL_TEXTURE_3D && dimension == ViewDimension.ThreeD) { return; }
	if (target == GL_TEXTURE_CUBE_MAP && dimension == ViewDimension.Cube) { return; }
	if (target == GL_TEXTURE_2D_ARRAY && dimension == ViewDimension.TwoDArray && whole) { return; }
	if (target == GL_TEXTURE_2D && dimension == ViewDimension.TwoD) { return; }
	if (target == GL_TEXTURE_2D_MULTISAMPLE && dimension == ViewDimension.TwoD) { return; }
	stop(
		`bind group entry ${binding}: a ${viewDimensionName(dimension)} view of ${layersName(t)} ` +
			`GPUTexture ${textureRecords.slots[t].id} cannot be sampled on gl without texture ` +
			"views (GL 4.3 glTextureView, absent in GLES3)",
	);
}

@noinline export function checkStorageView(entry: GPUBindGroupEntry, v: int32): void {
	const t = textureRecords.slotIndex(viewRecords.slots[v].texture);
	const dimension = views[v].dimension;
	if (dimension == ViewDimension.TwoD || dimension == ViewDimension.ThreeD) { return; }
	if (!viewRecords.slots[v].coversLayers(textureRecords.slots[t])) {
		stop(
			`bind group entry ${entry.binding}: a ${viewDimensionName(dimension)} storage view ` +
				"must cover the whole GPUTexture on gl, because glBindImageTexture binds one " +
				"layer or all of them",
		);
	}
}

function layersName(t: int32): string {
	if (textureRecords.slots[t].volume) { return "a 3d"; }
	if (textures[t].cubeMap) { return "a cube-map"; }
	return textureRecords.slots[t].layers > 1 ? "a 2d-array" : "a 2d";
}
