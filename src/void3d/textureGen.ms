import { FilterMode, Wrap } from "../gpu/state";
import { pcgHash } from "../particles/curve";
import { TextureData } from "./texture";

export const MAX_GENERATED_SIZE: int32 = 16384;
const OPAQUE_BLACK: uint32 = 0xFF000000;
const OPAQUE_WHITE: uint32 = 0xFFFFFFFF;
const DEFAULT_CUBE_GREY: uint32 = 0x202020;
const CUBE_FACE_COUNT: int32 = 6;

export enum TextureGenError {
	BadSize,
	BadAlpha,
}

export function validSize(width: int32, height: int32): boolean {
	return width >= 1 && height >= 1 && width <= MAX_GENERATED_SIZE &&
		height <= MAX_GENERATED_SIZE;
}

function alphaByte(alpha: float64): Result<uint32, TextureGenError> {
	if (Number.isNaN(alpha)) { return Result.err(TextureGenError.BadAlpha); }
	const scaled: float64 = alpha * 255.0;
	if (scaled <= 0.0) { return Result.ok(0 as uint32); }
	if (scaled >= 255.0) { return Result.ok(255 as uint32); }
	return Result.ok(scaled as uint32);
}

function rgbaWord(rgb: uint32, alpha: uint32): uint32 {
	const red: uint32 = (rgb >> 16) & 0xFF;
	const green: uint32 = (rgb >> 8) & 0xFF;
	const blue: uint32 = rgb & 0xFF;
	return (alpha << 24) | (blue << 16) | (green << 8) | red;
}

function filled(size: int32, pixel: uint32): TextureData {
	let pixels: Vec<uint32> = [];
	for (let i = 0; i < size * size; i++) { pixels.push(pixel); }
	return {
		pixels: move pixels,
		width: size,
		height: size,
		filter: FilterMode.Linear,
		wrap: Wrap.Clamp,
	};
}

export function fromColor(
	this typeof TextureData,
	rgb: uint32,
	alpha: float64,
): Result<TextureData, TextureGenError> {
	const alphaValue = try alphaByte(alpha);
	return Result.ok(filled(1, rgbaWord(rgb, alphaValue)));
}

export function genChecker(
	this typeof TextureData,
	size: int32,
): Result<TextureData, TextureGenError> {
	if (!validSize(size, size)) { return Result.err(TextureGenError.BadSize); }
	let data = filled(size, OPAQUE_WHITE);
	const half: int32 = size >> 1;
	for (let x = 0; x < half; x++) {
		for (let y = 0; y < half; y++) {
			data.pixels[y * size + x] = OPAQUE_BLACK;
			data.pixels[(y + half) * size + x + half] = OPAQUE_BLACK;
		}
	}
	return Result.ok(move data);
}

// PENDING3D: texture-noise-seeded
export function genNoise(
	this typeof TextureData,
	size: int32,
	seed: uint32,
): Result<TextureData, TextureGenError> {
	if (!validSize(size, size)) { return Result.err(TextureGenError.BadSize); }
	let data = filled(size, OPAQUE_BLACK);
	let draw: uint32 = seed;
	for (let x = 0; x < size; x++) {
		for (let y = 0; y < size; y++) {
			const grey: uint32 = pcgHash(draw) >> 24;
			draw += 1;
			data.pixels[y * size + x] =
				OPAQUE_BLACK | (grey << 16) | (grey << 8) | grey;
		}
	}
	return Result.ok(move data);
}

export function genDisc(
	this typeof TextureData,
	size: int32,
	rgb: uint32,
	alpha: float64,
): Result<TextureData, TextureGenError> {
	if (!validSize(size, size)) { return Result.err(TextureGenError.BadSize); }
	const alphaValue = try alphaByte(alpha);
	const inside: uint32 = rgbaWord(rgb, alphaValue);
	let data = filled(size, 0);
	const extent: float32 = size as float32;
	for (let y = 0; y < size; y++) {
		const clipY: float32 = ((2 * y + 1) as float32) / extent - 1.0;
		for (let x = 0; x < size; x++) {
			const clipX: float32 = ((2 * x + 1) as float32) / extent - 1.0;
			const lengthSquared: float32 = clipX * clipX + clipY * clipY;
			if (lengthSquared <= 1.0) { data.pixels[y * size + x] = inside; }
		}
	}
	return Result.ok(move data);
}

export function defaultCubeFaces(): Vec<uint32> {
	let faces: Vec<uint32> = [];
	const grey: uint32 = rgbaWord(DEFAULT_CUBE_GREY, 255);
	for (let face = 0; face < CUBE_FACE_COUNT; face++) { faces.push(grey); }
	return move faces;
}
