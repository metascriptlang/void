// Void Asset — the file of a texture this device samples, among one per family of GPU, as Godot
// (core/io/resource_importer.cpp:93-107 @e7cfa29) and PlayCanvas (asset.js:463-475 @e8346e7) pick:
//
//     loadImage(textureVariant({ bc: asset("./wall.bc.ktx2"), astc: asset("./wall.astc.ktx2"), other: asset("./wall.webp") }))

import { PixelFormat } from "../gpu/door";
import { blockFormatOn } from "../gpu/doorGpu.ms";

export interface TextureVariants {
	bc?: string;
	astc?: string;
	etc2?: string;
	other: string;
}

// BC first: Mesa says it has ETC2 and ASTC on desktop GPUs that have not (three.js
// KTX2Loader.js:270-285 @61de141). Call it once the device is set up.
export function textureVariant(files: TextureVariants): string {
	const bc = files.bc;
	if (bc !== null && blockFormatOn(PixelFormat.Bc1)) { return bc; }
	const astc = files.astc;
	if (astc !== null && blockFormatOn(PixelFormat.Astc4x4)) { return astc; }
	const etc2 = files.etc2;
	if (etc2 !== null && blockFormatOn(PixelFormat.Etc2Rgb8)) { return etc2; }
	return files.other;
}
