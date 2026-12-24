// The fullscreen passes of src/void3d/post3d.ms run on the CPU, as the oracle for what their
// emitted GLSL draws.

import { Wrap } from "../gpu/state";
import { Texture2d, Vec2f, Vec4f, vec2f, vec3f, vec4f } from "../shader/std";
import {
	BloomBindings,
	OutlineMaskBindings,
	PostInput,
	bloomDownsampleFirstFs,
	bloomDownsampleFs,
	bloomUpsampleFs,
	fullscreenVs,
	fxaaFs,
	outlineMaskFs,
	outlineMixFs,
	outlineWidthFs,
	saoFaded,
	saoOcclusion,
	saoScalableRadius,
	saoScreenRadius,
	saoTap,
	saoTapOffset,
	toneMapFs,
} from "../void3d/post3d";
import { approx } from "./helpers";
import { filled } from "./shaderValues";

function at(x: float32, y: float32): PostInput {
	return { position: { x, y, z: 0.5, w: 1.0 } };
}

function near(a: float32, b: float32): boolean { return Math.abs(a - b) < 1.0e-5; }

function near(a: Vec4f, b: Vec4f): boolean {
	return near(a.x, b.x) && near(a.y, b.y) && near(a.z, b.z) && near(a.w, b.w);
}

test "the fullscreen triangle's corner is its clip position at depth 0.5" {
	assert fullscreenVs({ position: vec2f(-1.0, 3.0) }).clip == vec4f(-1.0, 3.0, 0.5, 1.0);
}

function toneMapOf(hdr: Texture2d, exposure: float32, mode: float32, x: float32): Vec4f {
	return toneMapFs(at(x, 0.5), {
		hdrTexture: hdr,
		toneMapParams: { toneMap: vec4f(exposure, mode, 0.0, 0.0) },
	});
}

test "tone map keeps a transparent texel transparent and premultiplies its result again" {
	assert toneMapOf(filled(1, 1, vec4f(0.3, 0.2, 0.1, 0.0)), 1.0, 0.0, 0.5) == vec4f(0.0);
	assert near(toneMapOf(filled(1, 1, vec4f(0.5, 0.5, 0.5, 0.5)), 1.0, 0.0, 0.5), vec4f(0.5));
	const reinhard = toneMapOf(filled(1, 1, vec4f(1.0, 1.0, 1.0, 1.0)), 1.0, 1.0, 0.5);
	assert near(reinhard.x, 0.735356) && reinhard.w == 1.0;
}

test "tone map saturates an additive alpha at 1 and clamps a pixel past the target" {
	const c = toneMapOf(filled(2, 1, vec4f(2.0, 2.0, 2.0, 2.0)), 1.0, 0.0, 9.5);
	assert near(c, vec4f(1.0));
}

function bloomOf(source: Texture2d, threshold: Vec4f, blend: float32): BloomBindings {
	return {
		bloomSource: source,
		bloomSampler: { nearest: false, wrap: Wrap.Clamp },
		bloomParams: {
			bloomTexel: vec4f(0.25, 0.25, 0.25, 0.25),
			bloomBlend: vec4f(blend, 0.0, 0.0, 0.0),
			bloomThreshold: threshold,
		},
	};
}

test "bloom's 13 taps and 3x3 tent keep a flat colour's energy" {
	const flat = filled(4, 4, vec4f(0.6, 0.3, 0.1, 1.0));
	const down = bloomDownsampleFs(at(1.5, 1.5), bloomOf(flat, vec4f(0.0), 0.0));
	assert near(down, vec4f(0.6, 0.3, 0.1, 1.0));
	const up = bloomUpsampleFs(at(1.5, 1.5), bloomOf(flat, vec4f(0.0), 0.5));
	assert near(up, vec4f(0.3, 0.15, 0.05, 0.5));
}

test "bloom's first downsample averages fireflies per group, then thresholds" {
	const white = filled(4, 4, vec4f(1.0, 1.0, 1.0, 1.0));
	const karis = bloomDownsampleFirstFs(at(1.5, 1.5), bloomOf(white, vec4f(0.0), 0.0));
	const expected = (4.0 * 0.125 / (1.0 + 0.125 / 4.0) + 0.5 / (1.0 + 0.5 / 4.0)) as float32;
	assert near(karis, vec4f(expected, expected, expected, 1.0));
	const thresholded = bloomOf(white, vec4f(10.0, 9.0, 0.0, 0.0), 0.0);
	const above = bloomDownsampleFirstFs(at(1.5, 1.5), thresholded);
	assert near(above, vec4f(0.0, 0.0, 0.0, 1.0));
}

function leftSurfaceOf(width: float32): OutlineMaskBindings {
	const normal = filled(4, 1, vec4f(0.5, 0.5, 1.0, 1.0));
	for (let i = 8; i < 16; i++) { normal.texels[i] = 0.0; }
	return {
		outlineNormal: normal,
		outlineDepth: filled(4, 1, vec4f(0.5, 0.0, 0.0, 1.0)),
		outlineMaskParams: {
			outlineEdge: vec4f(width, 0.01, 0.9, 0.0),
		},
	};
}

test "the outline mask covers a surface pixel whose neighbour is empty, and no other" {
	assert outlineMaskFs(at(1.5, 0.5), leftSurfaceOf(1.0)) == vec4f(1.0);
	assert outlineMaskFs(at(0.5, 0.5), leftSurfaceOf(1.0)) == vec4f(0.0);
	assert outlineMaskFs(at(2.5, 0.5), leftSurfaceOf(1.0)) == vec4f(0.0);
	assert outlineMaskFs(at(0.5, 0.5), leftSurfaceOf(2.0)) == vec4f(1.0);
}

test "the mask draws the nearer side of a step in depth, whichever way the depth runs" {
	for (const reversed of [false, true]) {
		let b = leftSurfaceOf(1.0);
		b.outlineNormal = filled(4, 1, vec4f(0.5, 0.5, 1.0, 1.0));
		b.outlineMaskParams.outlineEdge.w = reversed ? 1.0 : 0.0;
		for (let i = 0; i < 4; i++) {
			const depth: float32 = i < 2 ? 0.2 : 0.8;
			b.outlineDepth.texels[i * 4] = reversed ? 1.0 - depth : depth;
		}
		assert outlineMaskFs(at(1.5, 0.5), b) == vec4f(1.0);
		assert outlineMaskFs(at(2.5, 0.5), b) == vec4f(0.0);
	}
}

function mixOf(blend: float32): Vec4f {
	return outlineMixFs(at(0.5, 0.5), {
		outlineLit: filled(2, 2, vec4f(0.2, 0.4, 0.6, 1.0)),
		outlineMask: filled(2, 2, vec4f(1.0, 1.0, 1.0, 1.0)),
		outlineLinearSampler: { nearest: false, wrap: Wrap.Clamp },
		outlineMixParams: {
			outlineColor: vec4f(1.0, 0.0, 0.0, 1.0),
			outlineMix: vec4f(blend, 0.0, 0.0, 0.0),
		},
	});
}

function facesMeetingAt4Of(width: float32): OutlineMaskBindings {
	const normal = filled(8, 1, vec4f(0.5, 0.5, 1.0, 1.0));
	for (let i = 4; i < 8; i++) {
		normal.texels[i * 4] = 1.0;
		normal.texels[i * 4 + 2] = 0.5;
	}
	let b = leftSurfaceOf(width);
	b.outlineNormal = normal;
	b.outlineDepth = filled(8, 1, vec4f(0.5, 0.0, 0.0, 1.0));
	return b;
}

test "the outline's crease reach rounds a tie to even, as WGSL's round does" {
	assert outlineMaskFs(at(1.5, 0.5), facesMeetingAt4Of(5.0)) == vec4f(0.0);
	assert outlineMaskFs(at(1.5, 0.5), facesMeetingAt4Of(6.0)) == vec4f(1.0);
	assert outlineMaskFs(at(2.5, 0.5), facesMeetingAt4Of(5.0)) == vec4f(1.0);
}

test "the outline mix blends the outline colour over the lit target by the mask" {
	assert near(mixOf(0.0), vec4f(0.2, 0.4, 0.6, 1.0));
	assert near(mixOf(1.0), vec4f(1.0, 0.0, 0.0, 1.0));
	assert near(mixOf(0.5), vec4f(0.6, 0.2, 0.3, 1.0));
}

function widthOf(invert: float32): Vec4f {
	return outlineWidthFs(at(1.5, 1.5), {
		outlineWidthMask: filled(4, 4, vec4f(0.25, 0.25, 0.25, 0.25)),
		outlineWidthSampler: { nearest: false, wrap: Wrap.Clamp },
		outlineWidthParams: { outlineWidth: vec4f(1.0, invert, 0.0, 0.0) },
	});
}

test "the outline width grows the covered side, or the uncovered one when inverted" {
	assert near(widthOf(0.0), vec4f(0.25));
	assert near(widthOf(1.0), vec4f(0.25));
}

function nearVec2(actual: Vec2f, x: float32, y: float32): boolean {
	return approx(actual.x, x) && approx(actual.y, y);
}

test "an SAO tap obscures by its offset along the normal, nothing past the radius or behind" {
	const up = vec3f(0.0, 0.0, 1.0);
	assert approx(saoTap(vec3f(0.0, 0.0, 0.5), up, 1.0, 0.01), 0.795072);
	assert approx(saoTap(vec3f(0.3, 0.0, 0.4), up, 1.0, 0.01), 0.632813);
	assert approx(saoTap(vec3f(0.0, 0.0, 0.5), up, 2.0, 0.01), 1.521184);
	assert saoTap(vec3f(0.0, 0.0, 2.0), up, 1.0, 0.01) == 0.0;
	assert saoTap(vec3f(0.0, 0.0, -0.5), up, 1.0, 0.01) == 0.0;
	assert saoTap(vec3f(0.5, 0.0, 0.0), up, 1.0, 0.01) == 0.0;
}

test "SAO taps walk a spiral outward, turned by the noise rotation" {
	assert nearVec2(saoTapOffset(0, 20, 7, 0.0), 0.011362, 0.022269);
	assert nearVec2(saoTapOffset(19, 20, 7, 1.0), 0.967836, -0.117975);
}

test "the SAO radius, occlusion and fades follow ScalableAO's" {
	assert approx(saoScreenRadius(1.0, 0.866025, 2.0), 0.433013);
	assert approx(saoScalableRadius(1.0, 1.718282), 2.0);
	assert approx(saoScalableRadius(0.5, 3.0), 1.193147);
	assert saoScalableRadius(1.0, 0.0) == 1.0;
	assert saoOcclusion(0.0, 20, 1.0) == 1.0;
	assert approx(saoOcclusion(10.0, 20, 1.0), 0.25);
	assert approx(saoOcclusion(5.0, 20, 0.5), 0.649519);
	assert saoOcclusion(30.0, 20, 1.0) == 0.0;
	assert saoFaded(0.25, 0.5, 1.0, 2.0, 10.0, 20.0) == 1.0;
	assert approx(saoFaded(0.25, 1.5, 1.0, 2.0, 10.0, 20.0), 0.625);
	assert saoFaded(0.25, 5.0, 1.0, 2.0, 10.0, 20.0) == 0.25;
	assert approx(saoFaded(0.25, 15.0, 1.0, 2.0, 10.0, 20.0), 0.625);
	assert saoFaded(0.25, 25.0, 1.0, 2.0, 10.0, 20.0) == 1.0;
}

// White above the diagonal x > y and black under it, the white at alpha 0.75, the black at 0.25.
function staircase(size: int32): Texture2d {
	const texels: float32[] = [];
	for (let y = 0; y < size; y++) {
		for (let x = 0; x < size; x++) {
			const white: float32 = x > y ? 1.0 : 0.0;
			texels.push(white);
			texels.push(white);
			texels.push(white);
			texels.push(x > y ? 0.75 : 0.25);
		}
	}
	return { width: size, height: size, texels };
}

function fxaaOf(source: Texture2d, x: float32, y: float32): Vec4f {
	return fxaaFs(at(x, y), {
		fxaaSource: source,
		fxaaSampler: { nearest: false, wrap: Wrap.Clamp },
	});
}

test "FXAA leaves a flat colour as it is and blends a stair of the diagonal" {
	const stairs = staircase(8);
	assert fxaaOf(stairs, 6.5, 1.5) == vec4f(1.0, 1.0, 1.0, 0.75);
	assert fxaaOf(stairs, 1.5, 6.5) == vec4f(0.0, 0.0, 0.0, 0.25);
	const step = fxaaOf(stairs, 4.5, 3.5);
	assert approx(step.x, 0.813443) && step.x == step.y && step.y == step.z && step.w == 0.75;
	const under = fxaaOf(stairs, 3.5, 3.5);
	assert approx(under.x, 0.186557) && under.w == 0.25;
	assert fxaaOf(filled(4, 4, vec4f(0.2, 0.4, 0.6, 1.0)), 1.5, 1.5) == vec4f(0.2, 0.4, 0.6, 1.0);
}
