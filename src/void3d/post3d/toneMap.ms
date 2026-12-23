import {
	Texture2d,
	Vec4f,
	binding,
	clamp,
	textureDimensions,
	textureLoad,
	vec2i,
	vec4f,
} from "../../shader/std";
import { linearToSrgb, toneCurved } from "../shader3d";
import { PostInput } from "./fullscreen";

export struct ToneMapParams {
	toneMap: Vec4f;
}

export struct ToneMapBindings {
	@binding(0) hdrTexture: Texture2d;
	@binding(0) toneMapParams: ToneMapParams;
}

// h3d.shader.pbr.ToneMapping over the HDR target: the linear colour times the exposure multiplier
// (toneMap.x), through the curve toneMap.y names, then encoded as the LDR target stores it. The
// target holds colour premultiplied by its alpha (a blend over a transparent clear), so the curve
// and the encode run on the straight colour and the result is premultiplied again, as the LDR
// presets store it; the alpha passes through for a caller compositing the target. An Rgba8 target
// saturates alpha at 1 (an additive layer adds to it); the HDR one does not, hence the clamp.
export function toneMapFs(input: PostInput, b: ToneMapBindings): Vec4f {
	const size = textureDimensions(b.hdrTexture, 0);
	const p = clamp(vec2i(input.position.xy), vec2i(0, 0), size - vec2i(1, 1));
	const texel = textureLoad(b.hdrTexture, p, 0);
	const alpha = clamp(texel.w, 0.0, 1.0);
	if (alpha <= 0.0) {
		return vec4f(0.0);
	}
	const straight = texel.xyz / alpha;
	const tone = b.toneMapParams.toneMap;
	return vec4f(linearToSrgb(toneCurved(straight * tone.x, tone.y)) * alpha, alpha);
}
