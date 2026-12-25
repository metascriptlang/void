import { createView, destroy, isAlive, texture } from "../../webgpu/device.ms";
import { GPUTexture, GPUTextureView } from "../../webgpu/types.ms";
import { CUBE_FACES, arrayImages, cubeImages } from "./images";
import { forgetApplied } from "./openPass";
import { ImageId, ImageViewId, NO_IMAGE, NO_VIEW } from "../handles";

export function doorMakeTextureView(image: ImageId): ImageViewId {
	const texture: GPUTexture = { id: image };
	if (cubeImages.includes(image)) {
		return texture.createView({
			label: "makeTextureView cube",
			dimension: "cube",
		}).id as ImageViewId;
	}
	if (arrayImages.includes(image)) {
		return texture.createView({
			label: "makeTextureView array",
			dimension: "2d-array",
		}).id as ImageViewId;
	}
	return texture.createView({ label: "makeTextureView" }).id as ImageViewId;
}

// One mip of a 2D image, to sample it alone or to draw into it.
export function doorMakeLevelView(image: ImageId, level: int32): ImageViewId {
	if (level < 0) { return NO_VIEW; }
	const texture: GPUTexture = { id: image };
	return texture.createView({
		label: "makeLevelView", dimension: "2d", baseMipLevel: level, mipLevelCount: 1,
	}).id as ImageViewId;
}

export function doorMakeCubeAttachmentView(image: ImageId, face: int32, level: int32): ImageViewId {
	if (face < 0 || face >= CUBE_FACES || level < 0) { return NO_VIEW; }
	const texture: GPUTexture = { id: image };
	return texture.createView({
		label: "makeCubeAttachmentView",
		dimension: "2d",
		baseMipLevel: level,
		mipLevelCount: 1,
		baseArrayLayer: face,
		arrayLayerCount: 1,
	}).id as ImageViewId;
}

export function doorMakeArrayAttachmentView(image: ImageId, layer: int32): ImageViewId {
	if (layer < 0) { return NO_VIEW; }
	const texture: GPUTexture = { id: image };
	return texture.createView({
		label: "makeArrayAttachmentView",
		dimension: "2d",
		baseArrayLayer: layer,
		arrayLayerCount: 1,
	}).id as ImageViewId;
}

export function doorViewAlive(view: ImageViewId): int32 {
	const textureView: GPUTextureView = { id: view };
	return textureView.isAlive() ? 1 : 0;
}

export function doorViewImage(view: ImageViewId): ImageId {
	const textureView: GPUTextureView = { id: view };
	return textureView.isAlive() ? textureView.texture().id as ImageId : NO_IMAGE;
}

export function doorDestroyView(view: ImageViewId): void {
	if (view == NO_VIEW) { return; }
	const textureView: GPUTextureView = { id: view };
	forgetApplied();
	textureView.destroy();
}
