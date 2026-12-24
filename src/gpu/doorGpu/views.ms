import { createView, destroy, isAlive, texture } from "../../webgpu/device.ms";
import { GPUTexture, GPUTextureView } from "../../webgpu/types.ms";
import { CUBE_FACES, arrayImages, cubeImages } from "./images";
import { forgetApplied } from "./openPass";

export function doorMakeTextureView(image: uint32): uint32 {
	const texture: GPUTexture = { id: image };
	if (cubeImages.includes(image)) {
		return texture.createView({ label: "makeTextureView cube", dimension: "cube" }).id;
	}
	if (arrayImages.includes(image)) {
		return texture.createView({ label: "makeTextureView array", dimension: "2d-array" }).id;
	}
	return texture.createView({ label: "makeTextureView" }).id;
}

// One mip of a 2D image, to sample it alone or to draw into it.
export function doorMakeLevelView(image: uint32, level: int32): uint32 {
	if (level < 0) { return 0; }
	const texture: GPUTexture = { id: image };
	return texture.createView({
		label: "makeLevelView", dimension: "2d", baseMipLevel: level, mipLevelCount: 1,
	}).id;
}

export function doorMakeCubeAttachmentView(image: uint32, face: int32, level: int32): uint32 {
	if (face < 0 || face >= CUBE_FACES || level < 0) { return 0; }
	const texture: GPUTexture = { id: image };
	return texture.createView({
		label: "makeCubeAttachmentView",
		dimension: "2d",
		baseMipLevel: level,
		mipLevelCount: 1,
		baseArrayLayer: face,
		arrayLayerCount: 1,
	}).id;
}

export function doorMakeArrayAttachmentView(image: uint32, layer: int32): uint32 {
	if (layer < 0) { return 0; }
	const texture: GPUTexture = { id: image };
	return texture.createView({
		label: "makeArrayAttachmentView",
		dimension: "2d",
		baseArrayLayer: layer,
		arrayLayerCount: 1,
	}).id;
}

export function doorViewAlive(view: uint32): int32 {
	const textureView: GPUTextureView = { id: view };
	return textureView.isAlive() ? 1 : 0;
}

export function doorViewImage(view: uint32): uint32 {
	const textureView: GPUTextureView = { id: view };
	return textureView.isAlive() ? textureView.texture().id : 0;
}

export function doorDestroyView(view: uint32): void {
	if (view == 0) { return; }
	const textureView: GPUTextureView = { id: view };
	forgetApplied();
	textureView.destroy();
}
