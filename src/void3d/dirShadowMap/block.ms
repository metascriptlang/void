import { ShadowSamplingKind } from "../shadowSamplingKind";
import { Vec4 } from "../../math/math3d";
import { SHADOW_UNIFORM_LENGTH, SHADOW_SPOT_BASE, SHADOW_CUBE_BASE } from "../gpu3d";
import { writeUniforms } from "../draw";
import { UniformError } from "../uniformPool";
import { ShadowKind, DirShadowMap, stopOnClosed, stopOnLostBlocks } from "./state";

export const TEXEL_DIAGONAL: float32 = Math.SQRT2 as float32;

// The PCF scale a part of the block carries: 0 reads one texel.
export function filterScaleOf(shadow: DirShadowMap): float32 {
	if (shadow.samplingKind == ShadowSamplingKind.None) { return 0.0; }
	if (shadow.samplingKind == ShadowSamplingKind.Pcf5 && shadow.kind != ShadowKind.Sun) {
		console.log(`void3d: a ${shadow.kind.toString()} shadow map samples with Pcf5, which ` +
			"only a sun map has; a spot or cube map takes None or Pcf");
		unreachable;
	}
	if (!(shadow.pcfScale > 0.0) || !Number.isFinite(shadow.pcfScale)) {
		console.log(`void3d: a Pcf shadow map with pcfScale ${shadow.pcfScale}; it must be ` +
			"a positive number of texels");
		unreachable;
	}
	return shadow.pcfScale;
}

export function writeVec4(values: Span<float32>, at: int32, v: Vec4): void {
	values[at] = v.x;
	values[at + 1] = v.y;
	values[at + 2] = v.z;
	values[at + 3] = v.w;
}

// The frame applies one shadow block, the first of the sun's, the spot's and the point's maps:
// it takes the spot's and the point's parts from their maps, or zeros them, so a map detached
// since the last frame shades nothing.
export function carryShadows(
	owner: DirShadowMap,
	spot: DirShadowMap | null,
	point: DirShadowMap | null,
): void {
	if (owner.closed) { stopOnClosed("carryShadows"); }
	for (let i = SHADOW_SPOT_BASE; i < SHADOW_UNIFORM_LENGTH; i++) {
		const from: DirShadowMap | null = i < SHADOW_CUBE_BASE ? spot : point;
		let value: float32 = 0.0;
		if (from !== null) { value = from.shadowValues[i]; }
		owner.shadowValues[i] = value;
	}
	const written: Result<int32, UniformError> =
		writeUniforms(owner.context, owner.shadowBlock, owner.shadowValues);
	if (!written.ok) { stopOnLostBlocks(); }
}
