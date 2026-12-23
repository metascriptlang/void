import { Vec4 } from "../../math/math3d";
import { DepthSource, PixelArtSettings } from "./settings";

// Outline from depth and normal edges (postFs). A pixel whose neighbor lies more than
// `depthThreshold` behind it is shaded by `depthShade`; one on a crease (normals closer than
// `normalThreshold` in cosine, same depth) is lit by `normalShade`.
export struct OutlineStyle {
	depthThreshold: float32;
	normalThreshold: float32;
	depthShade: float32;
	normalShade: float32;
}

// Depth fog, `start` to `end` in scene depth (0..1), blended up to `strength` toward `color`.
export struct Fog {
	start: float32;
	end: float32;
	strength: float32;
	color: Vec4;
}

export struct PixelArtLook {
	background: Vec4;
	outline: OutlineStyle;
	fog: Fog;
	// h3d.Matrix.colorSaturate: 0 leaves color alone, -1 is grey. Applied before the palette.
	saturation: float32;
}

export function hasValidRange(this fog: Fog): boolean {
	return Number.isFinite(fog.start) && Number.isFinite(fog.end) && fog.start < fog.end;
}

export function requireFogRange(this look: PixelArtLook, call: string): void {
	if (!look.fog.hasValidRange()) {
		console.log(`void3d: ${call} requires finite fog.start < fog.end`);
		unreachable;
	}
}

const ON: float32 = 1.0;
export const OFF: float32 = 0.0;

// postFs `features` and `depthUnpack`, after edge, fog and fogColor.
const POST_FEATURES: int32 = 12;
const POST_DEPTH_UNPACK: int32 = 16;
const POST_COLOR_ADJUST: int32 = 20;

export function flag(on: boolean): float32 {
	return on ? ON : OFF;
}

// The post pass uniform block (pixelArt3d.ms PostParams). `zeroToOne` is gpu3d's
// depthZeroToOne: GL stores clip z as (z + 1) / 2, which the unpack undoes.
export function writePostParams(
	this look: PixelArtLook,
	settings: PixelArtSettings,
	paletteLevels: int32,
	zeroToOne: boolean,
	out: Span<float32>,
): void {
	look.requireFogRange("writePostParams");
	out[0] = look.outline.depthThreshold;
	out[1] = look.outline.normalThreshold;
	out[2] = look.outline.depthShade;
	out[3] = look.outline.normalShade;
	out[4] = look.fog.start;
	out[5] = look.fog.end;
	out[6] = look.fog.strength;
	out[7] = OFF;
	out[8] = look.fog.color.x;
	out[9] = look.fog.color.y;
	out[10] = look.fog.color.z;
	out[11] = look.fog.color.w;
	out[POST_FEATURES] = flag(settings.outline);
	out[POST_FEATURES + 1] = flag(settings.palette);
	out[POST_FEATURES + 2] = flag(settings.depthSource == DepthSource.DepthTexture);
	out[POST_FEATURES + 3] = paletteLevels as float32;
	const scale: float32 = zeroToOne ? 1.0 : 2.0;
	const bias: float32 = zeroToOne ? 0.0 : -1.0;
	out[POST_DEPTH_UNPACK] = scale;
	out[POST_DEPTH_UNPACK + 1] = bias;
	out[POST_DEPTH_UNPACK + 2] = OFF;
	out[POST_DEPTH_UNPACK + 3] = OFF;
	out[POST_COLOR_ADJUST] = look.saturation;
	out[POST_COLOR_ADJUST + 1] = flag(look.background.w < 1.0);
	out[POST_COLOR_ADJUST + 2] = OFF;
	out[POST_COLOR_ADJUST + 3] = OFF;
}
