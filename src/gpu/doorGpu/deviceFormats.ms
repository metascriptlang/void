import { features, getCanvasConfiguration, has, isRenderable } from "../../webgpu/device.ms";
import {
	GPUCanvasConfiguration,
	GPUTextureFormat,
	compressionFeature,
} from "../../webgpu/types.ms";
import { stop } from "../stop";
import { device } from "./device";
import { PixelFormat, isDepthFormat, pixelFormatOf, textureFormatOf } from "./pixelFormat";

function environment(): GPUCanvasConfiguration {
	if (device.id == 0) { stop("a screen layout was resolved before gfxSetup made the device"); }
	return device.getCanvasConfiguration();
}

export function doorEnvironmentColorFormat(): PixelFormat {
	return pixelFormatOf(environment().format, "color format");
}

export function doorEnvironmentDepthFormat(): PixelFormat {
	return pixelFormatOf(environment().depthFormat, "depth format");
}

export function doorEnvironmentSampleCount(): int32 { return environment().sampleCount; }

export function colorTextureFormat(format: PixelFormat): GPUTextureFormat {
	if (format == PixelFormat.Default) { return device.getCanvasConfiguration().format; }
	return textureFormatOf(format);
}

export function depthTextureFormat(format: PixelFormat): GPUTextureFormat {
	if (format == PixelFormat.Default) {
		const depthFormat = device.getCanvasConfiguration().depthFormat;
		if (depthFormat == null) { stop("the canvas has no depth format"); }
		return depthFormat;
	}
	return textureFormatOf(format);
}

export function doorFormatRenderable(format: int32): boolean {
	const pixelFormat = format as PixelFormat;
	if (pixelFormat == PixelFormat.None || pixelFormat == PixelFormat.Default) {
		stop("formatRenderable was asked about PixelFormat " + pixelFormat.toString() +
			", which names no one format");
	}
	if (device.id == 0) { stop("formatRenderable was asked before gfxSetup made the device"); }
	return device.isRenderable(textureFormatOf(pixelFormat));
}

// A colour target in a format the device cannot render to is a caller error with a query to ask
// first (formatRenderable), so it stops naming the format; GLES3 and WebGL2 render to the float
// formats only with EXT_color_buffer_float, which isRenderable already folds in.
export function requireRenderable(call: string, format: PixelFormat): void {
	if (format == PixelFormat.Default || isDepthFormat(format)) { return; }
	const name = textureFormatOf(format);
	if (!device.isRenderable(name)) {
		stop(call + " of " + format.toString() + " (" + name + "), which this device cannot render to");
	}
}

// Whether the device samples this compressed format, true of one that is not compressed: ETC2 and ASTC
// are asked apart, so one is on where Feature.TextureCompressionEtc2Astc, which wants both, is off.
export function blockFormatOn(format: PixelFormat): boolean {
	const needed = compressionFeature(textureFormatOf(format));
	return needed == null || device.features().has(needed);
}
