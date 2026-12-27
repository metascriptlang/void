import { Sampler, Texture2d, Vec4f, textureSample } from "../shader/std";
import { PixelColor } from "../void2d/shader2d";

export struct AppTint {
	tint: Vec4f;
	amount: float32;
}

struct AppMaskBindings {
	appTint: AppTint;
	maskTex: Texture2d;
	maskSmp: Sampler;
	noiseTex: Texture2d;
	noiseSmp: Sampler;
}

export function appMasked(pixel: PixelColor, b: AppMaskBindings): PixelColor {
	const mask: Vec4f = textureSample(b.maskTex, b.maskSmp, pixel.uv);
	const noise: Vec4f = textureSample(b.noiseTex, b.noiseSmp, pixel.uv);
	return { color: pixel.color * mask.w + noise * b.appTint.amount, uv: pixel.uv };
}
