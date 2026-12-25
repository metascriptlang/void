import {
	createTexture,
	destroy,
	isAlive,
	readThisFrame,
	writeTexture,
} from "../../webgpu/device.ms";
import { GPUExtent3D, GPUTexture, GPUTextureDescriptor } from "../../webgpu/types.ms";
import { device } from "./device";
import { writeQueue } from "./frame";
import { forgetApplied } from "./openPass";
import { PixelFormat } from "./pixelFormat";
import { trackTexture, untrackTexture } from "./resident";
import { texelBytes, textureBytes } from "./textureBytes";
import { ImageId, NO_IMAGE } from "../handles";

export const CUBE_FACES: int32 = 6;

// Cube images by id, so a texture view of one samples it as a cube, as sokol's does.
export let cubeImages: Vec<ImageId> = [];
// Depth array images by id, so a texture view of one samples every layer, as sokol's does.
export let arrayImages: Vec<ImageId> = [];

export struct DataImage {
	id: ImageId;
	width: int32;
	height: int32;
	format: PixelFormat;
}

export let dataImages: Vec<DataImage> = [];

export function noteCubeImage(image: ImageId): void { cubeImages.push(image); }
export function noteArrayImage(image: ImageId): void { arrayImages.push(image); }
export function noteDataImage(image: DataImage): void { dataImages.push(image); }

export function forgetImages(): void {
	cubeImages.length = 0;
	arrayImages.length = 0;
	dataImages.length = 0;
}

export function makeTexture(descriptor: GPUTextureDescriptor, target: boolean): GPUTexture {
	const texture = device.createTexture(descriptor);
	if (texture.id != 0) {
		const levels = descriptor.mipLevelCount == 0 ? 1 : descriptor.mipLevelCount;
		const bytes = textureBytes(descriptor.format, descriptor.size, levels);
		trackTexture(texture.id as ImageId, bytes, target);
	}
	return texture;
}

// `data` is every row of every layer, tightly packed, and fills the first level.
export function makeImageOf<T>(
	descriptor: GPUTextureDescriptor, data: Readonly<Span<T>>,
): ImageId {
	const texture = makeTexture(descriptor, false);
	if (texture.id == 0) { return NO_IMAGE; }
	const bytesPerRow = descriptor.size.width * (texelBytes(descriptor.format) as int32);
	writeQueue().writeTexture(
		{ texture },
		data,
		{ offset: 0, bytesPerRow, rowsPerImage: descriptor.size.height },
		descriptor.size,
	);
	return texture.id as ImageId;
}

export function texture2dSize(width: int32, height: int32): GPUExtent3D {
	return { width, height, depthOrArrayLayers: 1 };
}

export function doorImageAlive(image: ImageId): int32 {
	const texture: GPUTexture = { id: image };
	return texture.isAlive() ? 1 : 0;
}

export function doorImageReadThisFrame(image: ImageId): int32 {
	const texture: GPUTexture = { id: image };
	return texture.isAlive() && texture.readThisFrame() ? 1 : 0;
}

export function doorDestroyImage(image: ImageId): void {
	if (image == NO_IMAGE) { return; }
	const cube = cubeImages.indexOf(image);
	if (cube >= 0) { cubeImages.splice(cube, 1); }
	const array = arrayImages.indexOf(image);
	if (array >= 0) { arrayImages.splice(array, 1); }
	const data = dataImages.findIndex((d) => d.id == image);
	if (data >= 0) { dataImages.splice(data, 1); }
	untrackTexture(image);
	forgetApplied();
	const texture: GPUTexture = { id: image };
	texture.destroy();
}
