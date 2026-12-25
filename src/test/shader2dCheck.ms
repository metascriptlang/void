// void2d's MetaScript shader stages on the CPU: their helpers against the T0 copies in sdf.ms,
// textGamma.ms, textSdf.ms and gradient.ms, and the stages a CPU can run (no derivatives).

import { Wrap } from "../gpu/state";
import { Texture2d, Vec2f, Vec4f, mat4x4f, vec2f, vec3f, vec4f } from "../shader/std";
import * as sdf from "../void2d/sdf";
import { dither4x4 } from "../void2d/gradient";
import { correctCoverage, gammaRatios } from "../void2d/textGamma";
import * as textSdf from "../void2d/textSdf";
import { blurredPixelCoverage } from "../../tests/oracle/coverage";
import {
	applyContrastAndGamma,
	BatchEffect,
	bayer4,
	blurFs,
	cardBlur,
	cardBlurCoverage,
	cardBlurShare,
	cornerRadius,
	coverageFromDistance,
	dashedBorderAlpha,
	erfApprox,
	batchColor,
	focalRadialT,
	gaussianPdf,
	roundClipCoverage,
	roundClipPoint,
	roundedRectDistance,
	sdfCoverage,
	shadowCoverage,
	spriteFs,
	UiAttributes,
	UiBindings,
	UiInput,
	UiVaryings,
	uiColor,
	uiVs,
	underlineDistance,
} from "../void2d/shader2d";
import { filled } from "./shaderValues";

function near(a: float32, b: float32): boolean { return Math.abs(a - b) < 1.0e-5; }

function near(a: Vec4f, b: Vec4f): boolean {
	return near(a.x, b.x) && near(a.y, b.y) && near(a.z, b.z) && near(a.w, b.w);
}

const RADII: float32[] = [0.0, 1.5, 12.0];
const SIGMAS: float32[] = [0.0, 1.5, 4.0];
const SHADOW_POINTS: float32[] = [-9.0, -2.0, 0.5, 7.0];
const COVERAGES: float32[] = [0.0, 0.2, 0.5, 0.9, 1.0];

test "the SDF helpers agree with sdf.ms, where the coverage oracle judges them" {
	const points: float32[] = [-7.5, -3.0, 0.0, 2.25, 6.0, 9.5];
	for (const x of points) {
		for (const y of points) {
			for (const r of RADII) {
				const expected = sdf.roundedRectDistance(x, y, 6.0, 4.0, r);
				assert near(roundedRectDistance(vec2f(x, y), vec2f(6.0, 4.0), r), expected);
			}
		}
		assert near(coverageFromDistance(x * 0.1, 0.75), sdf.coverageFromDistance(x * 0.1, 0.75));
		assert near(erfApprox(x * 0.3), sdf.erfApprox(x * 0.3));
		assert near(gaussianPdf(x, 2.5), sdf.gaussianPdf(x, 2.5));
	}
	assert coverageFromDistance(0.0, 0.0) == 1.0 && coverageFromDistance(0.1, 0.0) == 0.0;
}

test "a shadow's coverage agrees with sdf.ms, hard and blurred" {
	const radii = vec4f(2.0, 3.0, 0.5, 9.0);
	for (const sigma of SIGMAS) {
		for (const x of SHADOW_POINTS) {
			const p = vec2f(x, x * 0.5 - 1.0);
			const expected = sdf.shadowCoverage(p.x, p.y, 6.0, 4.0, 2.0, 3.0, 0.5, 9.0, 1.0, -1.0,
				sigma, 0.5);
			const actual = shadowCoverage(p, vec2f(6.0, 4.0), radii, vec2f(1.0, -1.0), sigma, 0.5);
			assert Math.abs(actual - expected) < 1.0e-4;
		}
	}
}

// Points over one quarter of a box and three sigma past it; the other three mirror it.
function quarterPoints(half: Vec2f, sigma: float32): Vec2f[] {
	let points: Vec2f[] = [];
	for (let i = 0; i < 9; i++) {
		for (let k = 0; k < 9; k++) {
			points.push(vec2f(
				(half.x + 3.0 * sigma) * (i as float32) / 8.0,
				(half.y + 3.0 * sigma) * (k as float32) / 8.0,
			));
		}
	}
	return points;
}

test "the closed form of a card's shadow is within 0.02 of the exact blur wherever it draws alone" {
	const sigma = 2.0;
	let worst: float32 = 0.0;
	let drawn: int32 = 0;
	for (const short of [10.0, 12.0, 20.0, 40.0]) {
		for (const ratio of [1.0, 1.5, 4.0]) {
			for (const radius of [0.0, 3.0, 4.0, 8.0, 18.0]) {
				const size = vec2f((short * ratio) as float32, short as float32);
				const r = radius as float32;
				if (r > size.y * 0.5 || cardBlurShare(size, r, sigma) < 1.0) { continue; }
				drawn += 1;
				const blur = cardBlur(size, r, sigma);
				for (const p of quarterPoints(size * 0.5, sigma)) {
					const exact =
						blurredPixelCoverage(p.x, p.y, size.x * 0.5, size.y * 0.5, r, 0.0, 0.0, sigma);
					const off = Math.abs(cardBlurCoverage(p, size, blur, sigma) - exact) as float32;
					if (off > worst) { worst = off; }
				}
			}
		}
	}
	console.log(`a card's shadow, worst error ${worst} over ${drawn} shapes`);
	assert worst <= 0.02;
	assert drawn == 42;
}

test "a pill, a circle, a wide blur and a hard shadow keep the integral" {
	assert cardBlurShare(vec2f(120.0, 32.0), 16.0, 4.0) == 0.0;
	assert cardBlurShare(vec2f(64.0, 64.0), 32.0, 6.0) == 0.0;
	assert cardBlurShare(vec2f(48.0, 48.0), 12.0, 16.0) == 0.0;
	assert cardBlurShare(vec2f(48.0, 48.0), 12.0, 0.0) == 0.0;
	assert cardBlurShare(vec2f(20.0, 12.0), 4.0, 2.0) == 1.0;
}

test "text gamma and SDF coverage agree with their T0 copies" {
	const ratios = gammaRatios(1.8);
	const asVec = vec4f(ratios.r0, ratios.r1, ratios.r2, ratios.r3);
	for (const c of COVERAGES) {
		const expected = correctCoverage(c, 0.9, 0.2, 0.1, 1.0, ratios);
		assert near(applyContrastAndGamma(c, { x: 0.9, y: 0.2, z: 0.1 }, 1.0, asVec), expected);
		assert near(sdfCoverage(c, 1.3), textSdf.sdfCoverage(c, 1.3));
	}
}

test "the 4x4 Bayer threshold is gradient.ms's, floored at negative pixels as GLSL's mod is" {
	for (let y = -5; y < 6; y++) {
		for (let x = -5; x < 6; x++) {
			const noise = (bayer4(vec2f(x as float32 + 0.5, y as float32 + 0.5)) - 7.5) /
				(16.0 * 255.0);
			assert near(noise as float32, dither4x4(x, y));
		}
	}
}

function uiAt(mode: float32): Vec4f {
	const out = uiVaryings(mode, vec2f(0.0, 0.0));
	return vec4f(out.vRadii.x, out.vUvAa.z, out.vLocalHalf.x, out.clipDistance.x);
}

function uiVaryings(mode: float32, corner: Vec2f): UiVaryings {
	return uiVs({
		corner,
		iAffine: vec4f(2.0, 0.0, 0.0, 2.0),
		iOriginSize: vec4f(10.0, 20.0, 8.0, 6.0),
		iUvRadii: vec4f(1.0, 2.0, 3.0, 4.0),
		iBorders: vec4f(0.0),
		iParams0: vec4f(mode, 0.0, 0.0, 0.0),
		iParams1: vec4f(0.0),
		iColorFill: vec4f(1.0),
		iColorBorder: vec4f(1.0),
		iColorExtra: vec4f(0.0),
		iClipRect: vec4f(8.0, 0.0, 100.0, 100.0),
	}, {
		ui_params: {
			viewport: vec4f(100.0, 100.0, 0.0, 1.0),
			clipU: vec4f(0.0),
			clipV: vec4f(0.0),
			clipRoundU: vec4f(0.0),
			clipRoundV: vec4f(0.0),
			clipRadii: vec4f(0.0),
			shift: vec4f(0.0),
		},
	});
}

test "a glyph keeps no radii and no antialiasing inflation; a box gets one device pixel" {
	assert uiAt(2.0) == vec4f(0.0, 0.0, -4.0, 2.0);
	assert uiAt(0.0) == vec4f(1.0, 0.5, -4.5, 1.0);
}

test "an app's shader reads 0 to 1 over a box and the texture's rect over an image and a glyph" {
	const centre = vec2f(0.5, 0.5);
	const quarter = vec2f(0.5, 0.21428571);
	for (const mode of [0.0, 1.0, 4.0]) {
		assert uiVaryings(mode as float32, centre).vUvAa.xy == centre;
		assert near(uiVaryings(mode as float32, quarter).vUvAa.y, 0.16666667);
	}
	for (const mode of [2.0, 3.0]) {
		assert uiVaryings(mode as float32, centre).vUvAa.xy == vec2f(2.0, 3.0);
	}
}

const LEFT_TOP = vec2f(0.0, 0.0);
const RIGHT_BOTTOM = vec2f(1.0, 1.0);

function clippedBox(corner: Vec2f, affine: Vec4f, clipU: Vec4f, clip: Vec4f): UiVaryings {
	return uiVs({
		corner,
		iAffine: affine,
		iOriginSize: vec4f(10.0, 20.0, 40.0, 20.0),
		iUvRadii: vec4f(0.0),
		iBorders: vec4f(0.0),
		iParams0: vec4f(0.0),
		iParams1: vec4f(0.0),
		iColorFill: vec4f(1.0),
		iColorBorder: vec4f(1.0),
		iColorExtra: vec4f(0.0),
		iClipRect: clip,
	}, {
		ui_params: {
			viewport: vec4f(200.0, 200.0, 0.0, 1.0),
			clipU,
			clipV: vec4f(0.0, 1.0, 0.0, 200.0),
			clipRoundU: vec4f(0.0),
			clipRoundV: vec4f(0.0),
			clipRadii: vec4f(0.0),
			shift: vec4f(4.0, 0.0, 0.0, 0.0),
		},
	});
}

test "an upright quad is cut to its clip rect, and every point keeps its place in the box" {
	const upright = vec4f(2.0, 0.0, 0.0, 2.0);
	const clip = vec4f(30.0, 0.0, 60.0, 40.0);
	const near0 = clippedBox(LEFT_TOP, upright, vec4f(0.0), clip);
	const far0 = clippedBox(RIGHT_BOTTOM, upright, vec4f(0.0), clip);
	assert near0.vPixel == vec2f(34.0, 19.0) && far0.vPixel == vec2f(64.0, 40.0);
	assert near0.vLocalHalf == vec4f(-10.0, -10.5, 20.0, 10.0);
	assert far0.vLocalHalf == vec4f(5.0, 0.0, 20.0, 10.0);
	assert near0.clipDistance.x == 0.0 && far0.clipDistance.y == 0.0;
	const gone = vec4f(150.0, 0.0, 180.0, 40.0);
	assert clippedBox(LEFT_TOP, upright, vec4f(0.0), gone).vPixel.x ==
		clippedBox(RIGHT_BOTTOM, upright, vec4f(0.0), gone).vPixel.x;
}

test "a turned quad, and any quad under a clip on turned axes, keeps its corners" {
	const clip = vec4f(30.0, 0.0, 60.0, 40.0);
	const turned = clippedBox(LEFT_TOP, vec4f(0.0, 2.0, -2.0, 0.0), vec4f(0.0), clip);
	assert turned.vLocalHalf == vec4f(-20.5, -10.5, 20.0, 10.0);
	const under = clippedBox(LEFT_TOP, vec4f(2.0, 0.0, 0.0, 2.0), vec4f(1.0, 0.0, 0.0, 200.0), clip);
	assert under.vLocalHalf == vec4f(-20.5, -10.5, 20.0, 10.0);
}

function spriteOf(premultiplied: float32): Vec4f {
	return spriteAt(premultiplied, vec4f(0.0), vec4f(0.0));
}

function spriteAt(premultiplied: float32, clipRound: Vec4f, clipCorners: Vec4f): Vec4f {
	return spriteFs({
		uv: vec2f(0.5, 0.5),
		color: vec4f(1.0, 1.0, 1.0, 0.5),
		srcPremult: premultiplied,
		clipDistance: vec4f(1.0),
		clipRound,
		clipCorners,
	}, {
		spriteTex: filled(1, 1, vec4f(0.8, 0.4, 0.2, 1.0)),
		spriteSmp: { nearest: true, wrap: Wrap.Clamp },
	});
}

test "the blur's taps sum to one and a sprite premultiplies a straight source" {
	const flat = filled(4, 4, vec4f(0.4, 0.2, 0.8, 1.0));
	const blurred = blurFs({ uv: vec2f(0.5, 0.5) }, {
		srcTex: flat,
		srcSmp: { nearest: false, wrap: Wrap.Clamp },
		blur_params: { dir: vec4f(0.25, 0.0, 0.0, 0.0) },
	});
	assert Math.abs(blurred.x - 0.4) < 1.0e-5 && Math.abs(blurred.w - 1.0) < 1.0e-5;
	assert near(spriteOf(0.0), vec4f(0.4, 0.2, 0.1, 0.5));
	assert near(spriteOf(1.0), vec4f(0.4, 0.2, 0.1, 0.5));
}

test "an underline is the straight bar, or a wave centred on the quad's left edge" {
	const half = vec2f(20.0, 3.0);
	const p = vec2f(4.0, 1.0);
	assert underlineDistance(p, half, vec4f(1.5, 0.0, 0.0, 0.0), 1.0) ==
		roundedRectDistance(p, half, 0.0);
	assert near(underlineDistance(vec2f(-20.0, 0.0), half, vec4f(1.5, 1.0, 0.0, 1.5), 1.0), -0.75);
}

test "a wave's period and height follow its unrounded thickness, its stroke the rounded one" {
	const half = vec2f(20.0, 2.25);
	const start = vec4f(1.0, 1.0, 0.0, 1.5);
	for (const crossing of [0.0, 6.75, 13.5, 20.25]) {
		assert near(underlineDistance(vec2f(crossing as float32 - 20.0, 0.0), half, start, 1.0), -0.5);
	}
	assert near(underlineDistance(vec2f(3.375 - 20.0, 1.2), half, start, 1.0), -0.5);
	const later = vec4f(1.0, 1.0, 5.0, 1.5);
	for (const x of [6.0, 8.5, 11.0]) {
		const p = vec2f(x as float32 - 20.0, 0.4);
		assert near(underlineDistance(p, half, start, 1.0),
			underlineDistance(p - vec2f(5.0, 0.0), half, later, 1.0));
	}
}

test "a dotted underline puts Ghostty's dots in each cell, phased by the line so runs join" {
	const half = vec2f(12.0, 0.5);
	const dotted = vec4f(1.0, 2.0, 0.0, 12.0);
	assert underlineDistance(vec2f(-10.5, 0.0), half, dotted, 1.0) < 0.0;
	assert underlineDistance(vec2f(-7.5, 0.0), half, dotted, 1.0) > 0.0;
	assert underlineDistance(vec2f(-4.5, 0.0), half, dotted, 1.0) < 0.0;
	assert underlineDistance(vec2f(1.5, 0.0), half, dotted, 1.0) < 0.0;
	const shifted = vec4f(1.0, 2.0, 12.0, 12.0);
	assert underlineDistance(vec2f(-10.5, 0.0), half, shifted, 1.0) ==
		underlineDistance(vec2f(-10.5, 0.0), half, dotted, 1.0);
	assert underlineDistance(vec2f(-10.5, 0.0), half, vec4f(1.0, 2.0, 3.0, 12.0), 1.0) > 0.0;
}

test "a dashed underline is Ghostty's third-plus-a-pixel dash, gap, then dash to the cell's end" {
	const half = vec2f(12.0, 0.5);
	const dashed = vec4f(1.0, 3.0, 0.0, 12.0);
	assert underlineDistance(vec2f(-10.0, 0.0), half, dashed, 1.0) < 0.0;
	assert underlineDistance(vec2f(-5.5, 0.0), half, dashed, 1.0) > 0.0;
	assert underlineDistance(vec2f(-1.0, 0.0), half, dashed, 1.0) < 0.0;
	assert underlineDistance(vec2f(11.0, 0.0), half, dashed, 1.0) < 0.0;
}

test "a clip with no radii covers every point, so a square clip's fragments keep their colour" {
	assert roundClipPoint(vec2f(3.0, 4.0), vec4f(1.0, 0.0, 9.0, 5.0), vec4f(0.0, 1.0, 9.0, 5.0),
		vec4f(0.0)) == vec4f(0.0);
	assert roundClipCoverage(vec4f(1000.0, -1000.0, 1.0, 1.0), vec4f(0.0)) == 1.0;
	assert spriteAt(0.0, vec4f(0.0), vec4f(0.0)) == spriteOf(0.0);
}

test "a rounded clip covers a pixel as the UI box with its corners does, in device pixels" {
	const scale: float32 = 1.5;
	const half = vec2f(20.0, 10.0);
	const radii = vec4f(8.0, 0.0, 4.0, 2.0);
	const local = [vec2f(-19.0, -9.0), vec2f(-17.2, -7.1), vec2f(19.9, -9.9), vec2f(18.5, 8.6),
		vec2f(-19.5, 9.5), vec2f(0.0, 0.0), vec2f(20.3, 0.0)];
	for (const p of local) {
		const box = coverageFromDistance(roundedRectDistance(p, half, cornerRadius(p, radii)),
			1.0 / scale);
		assert near(roundClipCoverage(vec4f(p * scale, half * scale), radii * scale), box);
	}
}

test "a rounded clip's point is the world point in its frame, and its fragment is scaled" {
	const round = roundClipPoint(vec2f(13.0, 7.0), vec4f(0.0, 2.0, 4.0, 6.0),
		vec4f(-2.0, 0.0, -30.0, 8.0), vec4f(1.0));
	assert round == vec4f(10.0, 4.0, 6.0, 8.0);
	const edge = vec4f(-3.0, -7.5, 4.0, 8.0);
	const coverage = roundClipCoverage(edge, vec4f(2.0, 0.0, 0.0, 0.0));
	assert coverage > 0.0 && coverage < 1.0;
	assert near(spriteAt(0.0, edge, vec4f(2.0, 0.0, 0.0, 0.0)), spriteOf(0.0) * coverage);
}

const NO_STOPS: Vec4f[4] = [vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0)];
const NO_COLORS: Vec4f[16] = [
	vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0),
	vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0),
];

const NO_EFFECT: BatchEffect = {
	colorMatrix: mat4x4f(vec4f(1.0, 0.0, 0.0, 0.0), vec4f(0.0, 1.0, 0.0, 0.0),
		vec4f(0.0, 0.0, 1.0, 0.0), vec4f(0.0, 0.0, 0.0, 1.0)),
	colorAdd: vec4f(0.0),
	colorKey: vec4f(0.0),
	gradientMeta: vec4f(0.0),
	gradientParams: vec4f(0.0),
	gradientColor0: vec4f(0.0),
	gradientColor1: vec4f(0.0),
	gradientColor2: vec4f(0.0),
	gammaRatios: vec4f(0.0),
	textParams: vec4f(0.0),
	sourceParams: vec4f(0.0),
	gradientStops: NO_STOPS,
	gradientRamp: NO_COLORS,
};

function batchAt(
	effect: BatchEffect, uv: Vec2f, color: Vec4f, pixel: Vec2f, uvDx: Vec2f, uvDy: Vec2f,
): Vec4f {
	return batchColor({
		uv,
		color,
		srcPremult: 0.0,
		coverageTexture: 0.0,
		clipDistance: vec4f(1.0),
		clipRound: vec4f(0.0),
		clipCorners: vec4f(0.0),
		pixel,
	}, {
		tex: filled(1, 1, vec4f(1.0)),
		smp: { nearest: true, wrap: Wrap.Clamp },
		void2d_fx: effect,
	}, uvDx, uvDy);
}

// The batch fragment of a ramp op at `uv`, undithered and untinted, unpremultiplied back.
function rampAt(kind: float32, focal: Vec2f, offsets: float32[], colors: Vec4f[], uv: Vec2f): Vec4f {
	let stops: Vec4f[4] = NO_STOPS;
	let ramp: Vec4f[16] = NO_COLORS;
	let lanes: float32[] = [];
	for (let i = 0; i < 16; i++) { lanes.push(i < (offsets.length as int32) ? offsets[i] : 0.0); }
	for (let g = 0; g < 4; g++) { stops[g] = vec4f(lanes[g * 4], lanes[g * 4 + 1], lanes[g * 4 + 2], lanes[g * 4 + 3]); }
	for (let i = 0; i < (colors.length as int32); i++) { ramp[i] = colors[i]; }
	const out = batchAt({
		...NO_EFFECT,
		gradientMeta: vec4f(kind, 0.0, 0.0, -1.0),
		gradientParams: vec4f(offsets.length as float32, focal.x, focal.y, 0.0),
		gradientStops: stops,
		gradientRamp: ramp,
	}, uv, vec4f(1.0), vec2f(0.0), vec2f(0.0), vec2f(0.0));
	return out.w > 0.0 ? vec4f(out.x / out.w, out.y / out.w, out.z / out.w, out.w) : out;
}

function linearAt(offsets: float32[], colors: Vec4f[], t: float32): Vec4f {
	return rampAt(5.0, vec2f(0.0, 0.0), offsets, colors, vec2f(t, 0.0));
}

const RED4: Vec4f = vec4f(1.0, 0.0, 0.0, 1.0);
const GREEN4: Vec4f = vec4f(0.0, 1.0, 0.0, 1.0);
const BLUE4: Vec4f = vec4f(0.0, 0.0, 1.0, 1.0);

test "a linear ramp pads with its end stops and mixes the two stops around t, unpremultiplied" {
	const offsets: float32[] = [0.0, 0.5, 0.8, 1.0];
	const logo: Vec4f[] = [vec4f(1.0, 1.0, 1.0, 0.0), vec4f(1.0, 1.0, 1.0, 0.4), vec4f(1.0, 1.0, 1.0, 0.8),
		vec4f(1.0, 1.0, 1.0, 1.0)];
	assert near(linearAt(offsets, logo, -0.25).w, 0.0);
	assert near(linearAt(offsets, logo, 0.25), vec4f(1.0, 1.0, 1.0, 0.2));
	assert near(linearAt(offsets, logo, 0.65), vec4f(1.0, 1.0, 1.0, 0.6));
	assert near(linearAt(offsets, logo, 0.9), vec4f(1.0, 1.0, 1.0, 0.9));
	assert near(linearAt(offsets, logo, 1.5), vec4f(1.0, 1.0, 1.0, 1.0));
	const late: float32[] = [0.25, 0.75];
	const pair: Vec4f[] = [RED4, BLUE4];
	assert near(linearAt(late, pair, 0.1), RED4);
	assert near(linearAt(late, pair, 0.5), vec4f(0.5, 0.0, 0.5, 1.0));
	assert near(linearAt(late, pair, 0.9), BLUE4);
}

test "a hard stop switches colour at its offset, and all 16 stops are read" {
	const hard: float32[] = [0.0, 0.5, 0.5, 1.0];
	const colors: Vec4f[] = [RED4, RED4, GREEN4, BLUE4];
	assert near(linearAt(hard, colors, 0.499), RED4);
	assert near(linearAt(hard, colors, 0.501), mix4(GREEN4, BLUE4, 0.002));
	let offsets: float32[] = [];
	let ramp: Vec4f[] = [];
	for (let i = 0; i < 16; i++) {
		offsets.push((i as float32) / 15.0);
		ramp.push(vec4f((i as float32) / 15.0, 0.0, 1.0 - (i as float32) / 15.0, 1.0));
	}
	assert near(linearAt(offsets, ramp, 0.7), vec4f(0.7, 0.0, 0.3, 1.0));
	assert near(linearAt(offsets, ramp, 0.97), vec4f(0.97, 0.0, 0.03, 1.0));
}

function mix4(a: Vec4f, b: Vec4f, t: float32): Vec4f {
	return vec4f(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t, a.w + (b.w - a.w) * t);
}

test "a focal radial's t puts the point on the circle of radius t centred at (1 - t) * focal" {
	assert near(focalRadialT(vec2f(0.6, 0.0), vec2f(0.0, 0.0)), 0.6);
	assert near(focalRadialT(vec2f(0.0, -0.3), vec2f(0.0, 0.0)), 0.3);
	const f = vec2f(0.5, 0.0);
	assert near(focalRadialT(f, f), 0.0);
	assert near(focalRadialT(vec2f(1.0, 0.0), f), 1.0);
	assert near(focalRadialT(vec2f(-1.0, 0.0), f), 1.0);
	assert near(focalRadialT(vec2f(0.75, 0.0), f), 0.5);
	assert near(focalRadialT(vec2f(-0.25, 0.0), f), 0.5);
	const g = vec2f(-0.3, 0.45);
	const points: Vec2f[] = [vec2f(0.2, 0.1), vec2f(-0.7, -0.6), vec2f(0.9, 0.9), vec2f(0.0, 0.0)];
	for (const p of points) {
		const t = focalRadialT(p, g);
		const cx = (1.0 - t) * g.x;
		const cy = (1.0 - t) * g.y;
		assert t >= 0.0;
		assert Math.abs(Math.sqrt((p.x - cx) * (p.x - cx) + (p.y - cy) * (p.y - cy)) - t) < 1.0e-5;
	}
	const pair: Vec4f[] = [RED4, BLUE4];
	assert near(rampAt(6.0, f, [0.0, 1.0], pair, vec2f(0.75, 0.0)), vec4f(0.5, 0.0, 0.5, 1.0));
	assert near(rampAt(6.0, f, [0.0, 1.0], pair, vec2f(2.0, 0.0)), BLUE4);
}

function slashAt(diagonal: float32, width: float32, unitsPerPixel: float32): Vec4f {
	return batchAt({
		...NO_EFFECT,
		gradientMeta: vec4f(3.0, 0.0, 0.0, -1.0),
		gradientParams: vec4f(14.0, width, 0.0, 0.0),
		gradientColor0: BLUE4,
		gradientColor1: RED4,
	}, vec2f(diagonal - 3.0, 3.0), vec4f(1.0), vec2f(0.0),
		vec2f(unitsPerPixel, 0.0), vec2f(0.0, unitsPerPixel));
}

test "a Graphics stripe's edge ramps over one device pixel across the stripe" {
	assert near(slashAt(2.5, 5.0, 1.0), RED4);
	assert near(slashAt(9.0, 5.0, 1.0), BLUE4);
	for (const edge of [0.0, 5.0, 14.0, -9.0]) {
		assert near(slashAt(edge as float32, 5.0, 1.0), vec4f(0.5, 0.0, 0.5, 1.0));
	}
	assert near(slashAt(5.3535534, 5.0, 1.0), vec4f(0.25, 0.0, 0.75, 1.0));
	assert near(slashAt(5.4, 5.0, 0.5), BLUE4);
}

test "a Graphics stripe as wide as its spacing leaves no seam, and one of no width paints nothing" {
	for (let d: float32 = -15.0; d < 30.0; d += 0.5) {
		assert near(slashAt(d, 14.0, 1.0), RED4);
		assert near(slashAt(d, 0.0, 1.0), BLUE4);
	}
}

function boxVaryings(radii: Vec4f, borders: Vec4f, params0: Vec4f, extra: Vec4f): UiVaryings {
	return uiVaryings({
		corner: vec2f(0.0, 0.0),
		iAffine: vec4f(1.5, 0.0, 0.0, 1.5),
		iOriginSize: vec4f(10.0, 20.0, 9.0, 5.0),
		iUvRadii: radii,
		iBorders: borders,
		iParams0: params0,
		iParams1: vec4f(0.0),
		iColorFill: vec4f(0.2, 0.4, 0.6, 0.6),
		iColorBorder: vec4f(0.9, 0.1, 0.3, 1.0),
		iColorExtra: extra,
		iClipRect: vec4f(0.0, 0.0, 100.0, 100.0),
	});
}

function uiVaryings(input: UiAttributes): UiVaryings {
	return uiVs(input, {
		ui_params: {
			viewport: vec4f(100.0, 100.0, 0.0, 1.0),
			clipU: vec4f(0.0),
			clipV: vec4f(0.0),
			clipRoundU: vec4f(0.0),
			clipRoundV: vec4f(0.0),
			clipRadii: vec4f(0.0),
			shift: vec4f(0.0),
		},
	});
}

function boxColor(v: UiVaryings, p: Vec2f): Vec4f { return boxColorAt(v, p, vec2f(0.0)); }

function boxColorAt(v: UiVaryings, p: Vec2f, pixel: Vec2f): Vec4f {
	const input: UiInput = {
		vLocalHalf: vec4f(p, v.vLocalHalf.zw),
		vUvAa: v.vUvAa,
		vRadii: v.vRadii,
		vBorders: v.vBorders,
		vParams0: v.vParams0,
		vParams1: v.vParams1,
		vFill: v.vFill,
		vBorder: v.vBorder,
		vExtra: v.vExtra,
		clipDistance: vec4f(1.0),
		clipRound: vec4f(0.0),
		clipCorners: vec4f(0.0),
		vPixel: pixel,
	};
	return uiColor(input, uiBindings(filled(1, 1, vec4f(1.0)), true));
}

function uiBindings(uiTex: Texture2d, nearest: boolean): UiBindings {
	return {
		uiTex,
		uiSmp: { nearest, wrap: Wrap.Clamp },
		ui_fx: {
			gammaRatios: vec4f(0.0),
			textParams: vec4f(0.0),
			colorMatrix: mat4x4f(vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0)),
			colorAdd: vec4f(0.0),
			colorKey: vec4f(0.0),
			effectParams: vec4f(0.0),
		},
	};
}

function pictureColor(tile: Vec4f, uv: Vec2f): Vec4f {
	const red: float32[] = [1.0, 0.0, 0.0, 1.0];
	const green: float32[] = [0.0, 1.0, 0.0, 1.0];
	const sheet: Texture2d = { width: 4, height: 1, texels: [...red, ...red, ...green, ...green] };
	return uiColor({
		vLocalHalf: vec4f(0.0, 0.0, 10.0, 10.0),
		vUvAa: vec4f(uv, 1.0, 3.0),
		vRadii: vec4f(0.0),
		vBorders: vec4f(0.0),
		vParams0: tile.xyz,
		vParams1: vec4f(0.0, 0.0, tile.w, 0.0),
		vFill: vec4f(1.0),
		vBorder: vec4f(0.0),
		vExtra: vec4f(0.0),
		clipDistance: vec4f(1.0),
		clipRound: vec4f(0.0),
		clipCorners: vec4f(0.0),
		vPixel: vec2f(0.0),
	}, uiBindings(sheet, false));
}

test "a styled picture cut from a sheet takes nothing from the picture beside it, mirrored too" {
	const red = vec4f(1.0, 0.0, 0.0, 1.0);
	const green = vec4f(0.0, 1.0, 0.0, 1.0);
	for (const u of [0.0, 0.25, 0.49, 0.5, 0.52]) {
		assert near(pictureColor(vec4f(0.0, 0.0, 0.5, 1.0), vec2f(u as float32, 0.5)), red);
		assert near(pictureColor(vec4f(0.5, 0.0, 0.0, 1.0), vec2f(u as float32, 0.5)), red);
	}
	assert near(pictureColor(vec4f(0.5, 0.0, 1.0, 1.0), vec2f(0.5, 0.5)), green);
	assert near(pictureColor(vec4f(0.0, 0.0, 1.0, 1.0), vec2f(0.5, 0.5)), vec4f(0.5, 0.5, 0.0, 1.0));
}

test "a colour glyph's instance names no tile and samples where its corners say" {
	assert near(pictureColor(vec4f(0.0), vec2f(0.5, 0.5)), vec4f(0.5, 0.5, 0.0, 1.0));
}

test "a styled picture thinner than a texel samples its middle" {
	const thin = vec4f(0.45, 0.0, 0.55, 1.0);
	assert near(pictureColor(thin, vec2f(0.45, 0.5)), pictureColor(thin, vec2f(0.55, 0.5)));
}

test "a box with no corner, border, dash, gradient or shadow shades as the full box path does" {
	const plain = boxVaryings(vec4f(0.0), vec4f(0.0), vec4f(0.0), vec4f(0.0));
	const dashed = boxVaryings(vec4f(0.0), vec4f(0.0), vec4f(0.0, 2.0, 0.0, 0.0), vec4f(0.0));
	const points: float32[] = [-5.2, -4.5, -4.3, -2.0, 0.0, 1.7, 2.4, 2.5, 2.6, 4.4, 4.5, 4.9];
	for (const x of points) {
		for (const y of points) {
			const p = vec2f(x, y);
			assert boxColor(plain, p) == boxColor(dashed, p);
		}
	}
	assert near(boxColor(plain, vec2f(0.0)), vec4f(0.12, 0.24, 0.36, 0.6));
	assert boxColor(plain, vec2f(9.0, 0.0)) == vec4f(0.0);
}

test "a box and its drop shadow in one instance shade as the box over the shadow, opaque or not" {
	const alone = boxVaryings(vec4f(1.5), vec4f(1.0), vec4f(0.0), vec4f(0.0));
	const halfBox = alone.vLocalHalf.zw;
	const offset = vec2f(1.0, -1.0);
	const sigma = 1.5;
	for (const alpha of [0.6, 1.0]) {
		const box: UiVaryings = { ...alone, vFill: vec4f(0.2, 0.4, 0.6, alpha as float32) };
		const both: UiVaryings = {
			...box, vLocalHalf: vec4f(vec2f(0.0), halfBox + vec2f(3.0 * sigma + 1.0)),
			vParams1: vec4f(offset, sigma, 0.0), vExtra: vec4f(0.1, 0.7, 0.2, 0.5),
		};
		for (let x: float32 = -9.75; x < 10.0; x += 0.75) {
			for (let y: float32 = -7.75; y < 8.0; y += 0.75) {
				const p = vec2f(x, y);
				const over = boxColor(box, p);
				const cast = shadowCoverage(p, halfBox, vec4f(1.5), offset, sigma, box.vUvAa.z) * 0.5;
				const under = vec4f(0.1 * cast, 0.7 * cast, 0.2 * cast, cast);
				assert near(boxColor(both, p), over + under * (1.0 - over.w));
			}
		}
	}
}

// A 40x24 shape's instance and what casts its shadow: a card whose quad holds it, or a shadow alone.
function castInstance(alone: boolean, inset: boolean, radii: Vec4f, spread: float32): UiAttributes {
	const sigma = 3.0;
	const margin = inset ? vec2f(0.0) : vec2f(3.0 * sigma + 2.0, 3.0 * sigma + 1.0);
	const flag: float32 = inset ? 1.0 : 0.0;
	const mode: float32 = alone ? 1.0 : 0.0;
	return {
		corner: vec2f(0.0),
		iAffine: vec4f(1.0, 0.0, 0.0, 1.0),
		iOriginSize: vec4f(vec2f(0.0), vec2f(40.0, 24.0) + 2.0 * margin),
		iUvRadii: radii,
		iBorders: alone ? vec4f(20.0, 12.0, sigma, flag) : vec4f(0.0),
		iParams0: vec4f(mode, 0.0, 0.0, 0.0),
		iParams1: alone ? vec4f(2.0, -1.0, spread, 0.0) : vec4f(2.0, -1.0, sigma, 2.0 * flag),
		iColorFill: vec4f(0.0),
		iColorBorder: vec4f(0.0),
		iColorExtra: vec4f(1.0),
		iClipRect: vec4f(0.0, 0.0, 200.0, 200.0),
	};
}

test "a card and a shadow alone draw the closed form, dropped or inset, spread or not" {
	for (const alone of [false, true]) {
		for (const inset of [false, true]) {
			for (const spread of [0.0, 1.0, -1.0]) {
				const grown: float32 = alone ? (inset ? -spread : spread) as float32 : 0.0;
				const size = vec2f(40.0 + 2.0 * grown, 24.0 + 2.0 * grown);
				const blur = cardBlur(size, inset ? 4.0 + grown : 4.0, 3.0);
				const v = uiVaryings(castInstance(alone, inset, vec4f(4.0), spread as float32));
				for (const p of quarterPoints(vec2f(20.0, 12.0), 3.0)) {
					const outer = coverageFromDistance(
						roundedRectDistance(p, vec2f(20.0, 12.0), 4.0), v.vUvAa.z);
					const cast = cardBlurCoverage(p - vec2f(2.0, -1.0), size, blur, 3.0);
					assert near(boxColor(v, p).w, inset ? (1.0 - cast) * outer : cast);
				}
			}
		}
	}
}

test "a shadow under corners of several radii keeps the integral" {
	const radii = vec4f(4.0, 4.0, 4.0, 1.0);
	const v = uiVaryings(castInstance(false, false, radii, 0.0));
	for (const p of quarterPoints(vec2f(20.0, 12.0), 3.0)) {
		const cast = shadowCoverage(p, vec2f(20.0, 12.0), radii, vec2f(2.0, -1.0), 3.0, v.vUvAa.z);
		assert near(boxColor(v, p).w, cast);
	}
}

test "a card with an even border over its shadow shades as the full box path does" {
	for (const width of [0.0, 1.0, 5.0]) {
		const card: UiVaryings = {
			...uiVaryings(castInstance(false, false, vec4f(4.0), 0.0)),
			vBorders: vec4f(width as float32), vFill: vec4f(0.2, 0.4, 0.6, 0.7),
			vBorder: vec4f(0.9, 0.3, 0.1, 0.8),
		};
		const full: UiVaryings = { ...card, vParams0: vec3f(1.0e-9, card.vParams0.y, card.vParams0.z) };
		for (let x: float32 = -31.0; x < 31.5; x += 0.75) {
			for (let y: float32 = -22.0; y < 22.5; y += 0.75) {
				assert near(boxColor(card, vec2f(x, y)), boxColor(full, vec2f(x, y)));
			}
		}
	}
}

test "a card that rounds into a pill moves no pixel of its shadow at once" {
	let before: float32[] = [];
	const points = quarterPoints(vec2f(20.0, 12.0), 3.0);
	for (let radius: float32 = 6.0; radius <= 12.0; radius += 0.125) {
		const v = uiVaryings(castInstance(false, false, vec4f(radius), 0.0));
		const now: float32[] = points.map((p) => boxColor(v, p).w);
		for (let i = 0; i < before.length; i++) { assert Math.abs(now[i] - before[i]) < 0.02; }
		before = now;
	}
}

function linearBox(angle: float32, half: Vec2f, fromStop: float32, toStop: float32): UiVaryings {
	const v = boxVaryings(vec4f(0.0), vec4f(0.0), vec4f(0.0, 0.0, 1.0, 0.0), vec4f(0.0, 0.0, 1.0, 1.0));
	return {
		...v, vLocalHalf: vec4f(0.0, 0.0, half.x, half.y), vParams1: vec4f(angle, fromStop, toStop, 0.0),
		vFill: vec4f(1.0, 0.0, 0.0, 1.0),
	};
}

test "a linear fill keeps its CSS angle in a wide and a tall box, and ends at the corners" {
	for (const half of [vec2f(100.0, 25.0), vec2f(25.0, 100.0), vec2f(60.0, 60.0)]) {
		const v = linearBox(45.0, half, 0.0, 1.0);
		const middle = boxColor(v, vec2f(0.0));
		assert near(middle, vec4f(0.5, 0.0, 0.5, 1.0));
		for (const along of [-20.0, -7.0, 11.0, 20.0]) {
			assert near(boxColor(v, vec2f(along as float32)), middle);
		}
		const inset = vec2f(half.x - 2.0, 2.0 - half.y);
		const toward = 1.0 - 2.0 / (half.x + half.y);
		assert near(boxColor(v, inset), vec4f(1.0 - toward, 0.0, toward, 1.0));
		assert near(boxColor(v, vec2f(0.0) - inset), vec4f(toward, 0.0, 1.0 - toward, 1.0));
	}
}

test "a linear fill along an axis runs edge to edge, and equal stops switch at the stop" {
	const right = linearBox(90.0, vec2f(100.0, 25.0), 0.0, 1.0);
	assert near(boxColor(right, vec2f(-50.0, 10.0)), vec4f(0.75, 0.0, 0.25, 1.0));
	const up = linearBox(0.0, vec2f(100.0, 25.0), 0.0, 1.0);
	assert near(boxColor(up, vec2f(60.0, -12.5)), vec4f(0.25, 0.0, 0.75, 1.0));
	const hard = linearBox(90.0, vec2f(100.0, 25.0), 0.5, 0.5);
	assert near(boxColor(hard, vec2f(-1.0, 0.0)), vec4f(1.0, 0.0, 0.0, 1.0));
	assert near(boxColor(hard, vec2f(1.0, 0.0)), vec4f(0.0, 0.0, 1.0, 1.0));
}

test "a translucent border shows the fill under it, and an opaque one hides it as the card fades" {
	const border = vec4f(1.0);
	const ring = vec2f(-4.0, 0.0);
	const seeThrough = boxVaryings(vec4f(0.0), border, vec4f(0.0, 0.5, 0.0, 0.0), vec4f(0.0));
	const under = boxColor({ ...seeThrough, vBorder: vec4f(0.9, 0.1, 0.3, 0.4) }, ring);
	assert near(under, vec4f(0.36 + 0.06, 0.04 + 0.12, 0.12 + 0.18, 0.7));
	const opaque = boxVaryings(vec4f(0.0), border, vec4f(0.0), vec4f(0.0));
	const faded = boxColor({ ...opaque, vBorder: vec4f(0.9, 0.1, 0.3, 0.8) }, ring);
	assert near(faded, vec4f(0.72, 0.08, 0.24, 0.8));
}

test "a dashed border's gap shows the fill" {
	const v = boxVaryings(vec4f(0.0), vec4f(1.0), vec4f(0.0, 2.0, 0.0, 0.0), vec4f(0.0));
	let gaps: int32 = 0;
	for (let x: float32 = -3.4; x < 3.5; x += 0.2) {
		const p = vec2f(x, -2.0);
		const dash = dashedBorderAlpha(p, vec2f(4.5, 2.5), vec4f(0.0), vec4f(1.0), v.vUvAa.z);
		if (dash == 0.0) { gaps = gaps + 1; }
		assert near(boxColor(v, p).w, dash + 0.6 * (1.0 - dash));
	}
	assert gaps > 0;
}

// The inside of CSS's padding edge: the box inset per side, each corner a quarter ellipse with the
// outer arc's centre.
function insidePadding(p: Vec2f, half: Vec2f, radius: float32, borders: Vec4f): boolean {
	if (p.x < borders.x - half.x || p.x > half.x - borders.z) { return false; }
	if (p.y < borders.y - half.y || p.y > half.y - borders.w) { return false; }
	const rx = radius - (p.x < 0.0 ? borders.x : borders.z);
	const ry = radius - (p.y < 0.0 ? borders.y : borders.w);
	const x = (Math.abs(p.x) as float32 - half.x + radius) / rx;
	const y = (Math.abs(p.y) as float32 - half.y + radius) / ry;
	return rx <= 0.0 || ry <= 0.0 || x <= 0.0 || y <= 0.0 || x * x + y * y <= 1.0;
}

function paddingShare(centre: Vec2f, half: Vec2f, radius: float32, borders: Vec4f): float32 {
	let inside: int32 = 0;
	for (let sy = 0; sy < 16; sy++) {
		for (let sx = 0; sx < 16; sx++) {
			const at = centre + vec2f((sx as float32 - 7.5) / 16.0, (sy as float32 - 7.5) / 16.0);
			if (insidePadding(at, half, radius, borders)) { inside = inside + 1; }
		}
	}
	return (inside as float32) / 256.0;
}

function worstInnerCorner(half: Vec2f, radius: float32, borders: Vec4f): float32 {
	const box = boxVaryings(vec4f(radius), borders, vec4f(0.0), vec4f(0.0));
	const v: UiVaryings = {
		...box, vLocalHalf: vec4f(vec2f(0.0), half), vUvAa: vec4f(0.0, 0.0, 1.0, 0.0),
		vFill: vec4f(1.0), vBorder: vec4f(0.0),
	};
	const arc: float32 = Math.min(radius, half.x, half.y) as float32;
	let worst: float32 = 0.0;
	for (let y = 0.5 - half.y; y < half.y; y += 1.0) {
		for (let x = 0.5 - half.x; x < half.x; x += 1.0) {
			const p = vec2f(x, y);
			const error = Math.abs(boxColor(v, p).w - paddingShare(p, half, arc, borders)) as float32;
			if (error > worst) { worst = error; }
		}
	}
	return worst;
}

test "a border of unequal sides turns its inner corner on CSS's ellipse" {
	const accent = worstInnerCorner(vec2f(40.0, 20.0), 12.0, vec4f(4.0, 1.0, 1.0, 1.0));
	const heavy = worstInnerCorner(vec2f(40.0, 20.0), 12.0, vec4f(8.0, 1.0, 1.0, 1.0));
	const circle = worstInnerCorner(vec2f(24.0, 24.0), 24.0, vec4f(4.0, 1.0, 2.0, 3.0));
	const pill = worstInnerCorner(vec2f(40.0, 16.0), 999.0, vec4f(4.0, 1.0, 1.0, 3.0));
	const tab = worstInnerCorner(vec2f(40.0, 20.0), 2.0, vec4f(1.0, 1.0, 1.0, 6.0));
	console.log(`inner corner, worst error: ${accent} ${heavy} ${circle} ${pill} ${tab}`);
	assert accent < 0.08 && heavy < 0.08 && circle < 0.08 && pill < 0.08 && tab < 0.08;
}

function ditheredBox(from: Vec4f, to: Vec4f): UiVaryings {
	const v = boxVaryings(vec4f(0.0), vec4f(0.0), vec4f(0.0, 0.0, 1.0, 2.0), to);
	return {
		...v, vLocalHalf: vec4f(0.0, 0.0, 512.0, 2.0), vParams1: vec4f(90.0, 0.0, 1.0, 0.0),
		vFill: from,
	};
}

// The rms error, in levels, of 4x4 pixel means of the box over a gray backdrop in an 8-bit target.
function bandingOver(v: UiVaryings, backdrop: float32): float32 {
	const from = v.vFill;
	const to = v.vExtra;
	let sum: float64 = 0.0;
	for (let cell = 0; cell < 256; cell++) {
		let seen: float64 = 0.0;
		let exact: float64 = 0.0;
		for (let k = 0; k < 16; k++) {
			const at = vec2f((cell * 4 + k % 4) as float32 + 0.5, (k / 4) as float32 + 0.5);
			const c = boxColorAt(v, at - vec2f(512.0, 2.0), at);
			seen += Math.round((c.x + backdrop * (1.0 - c.w)) * 255.0);
			const t = at.x / 1024.0;
			const alpha = from.w + (to.w - from.w) * t;
			exact += ((from.x + (to.x - from.x) * t) * alpha + backdrop * (1.0 - alpha)) * 255.0;
		}
		sum += (seen - exact) * (seen - exact) / 256.0;
	}
	return Math.sqrt(sum / 256.0) as float32;
}

test "a dithered fade averages to its exact colour over a light and a dark backdrop" {
	const scrim = bandingOver(ditheredBox(vec4f(0.0, 0.0, 0.0, 0.25), vec4f(0.0)), 1.0);
	const sheen = bandingOver(ditheredBox(vec4f(1.0, 1.0, 1.0, 0.0), vec4f(1.0, 1.0, 1.0, 0.08)), 0.094);
	const panel = bandingOver(ditheredBox(vec4f(0.063, 0.063, 0.063, 1.0), vec4f(0.094, 0.094, 0.094, 1.0)), 1.0);
	console.log(`dither, rms of 4x4 means in levels: scrim ${scrim} sheen ${sheen} panel ${panel}`);
	assert scrim < 0.08 && sheen < 0.08 && panel < 0.025;
}

test "dither leaves an opaque fill opaque and a clear one clear" {
	const solid = ditheredBox(vec4f(0.4, 0.4, 0.4, 1.0), vec4f(0.6, 0.6, 0.6, 1.0));
	const clear = ditheredBox(vec4f(0.4, 0.4, 0.4, 0.0), vec4f(0.6, 0.6, 0.6, 0.0));
	for (let k = 0; k < 16; k++) {
		const pixel = vec2f((k % 4) as float32 + 0.5, (k / 4) as float32 + 0.5);
		assert boxColorAt(solid, vec2f(3.0, 0.0), pixel).w == 1.0;
		assert boxColorAt(clear, vec2f(3.0, 0.0), pixel) == vec4f(0.0);
	}
}

test "a Graphics gradient dithers the colour its tint fades" {
	const ramp: BatchEffect = {
		...NO_EFFECT, gradientMeta: vec4f(1.0, 0.0, 1.0, -1.0),
		gradientColor0: vec4f(0.0, 0.0, 0.0, 1.0), gradientColor1: vec4f(0.0, 0.0, 0.0, 1.0),
	};
	const at = (x: float32): float32 => batchAt(ramp, vec2f(0.5, 0.0), vec4f(1.0, 1.0, 1.0, 0.25),
		vec2f(x, 0.5), vec2f(0.0), vec2f(0.0)).w;
	assert at(0.5) < 0.25 && at(1.5) > 0.25;
}

// A selected row 100 wide and 20 tall, its neighbours as the emitter hands them: the x of the row
// above or below from this row's left edge, and its width.
function rowCoverage(neighbours: Vec4f, p: Vec2f): float32 {
	const v = boxVaryings(vec4f(0.0), vec4f(50.0, 10.0, 2.0, 0.0), vec4f(0.0), vec4f(0.0));
	return boxColor({
		...v, vLocalHalf: vec4f(0.0, 0.0, 58.0, 10.0), vUvAa: vec4f(0.0, 0.0, 1.0, 5.0),
		vBorders: vec4f(50.0, 10.0, 2.0, 0.0), vParams1: neighbours, vFill: vec4f(1.0),
	}, p).w;
}

test "rows of one width keep a straight selection edge through every join" {
	const same = vec4f(0.0, 100.0, 0.0, 100.0);
	for (let y: float32 = -9.5; y < 10.0; y += 1.0) {
		assert rowCoverage(same, vec2f(-49.5, y)) == 1.0;
		assert rowCoverage(same, vec2f(49.5, y)) == 1.0;
		assert rowCoverage(same, vec2f(-50.5, y)) == 0.0;
		assert rowCoverage(same, vec2f(50.5, y)) == 0.0;
	}
}

test "a ragged selection rounds the longer row's corner and fills the shorter row's" {
	const shorterBelow = vec4f(0.0, 0.0, 0.0, 70.0);
	const longerAbove = vec4f(0.0, 130.0, 0.0, 0.0);
	for (const d of [0.5, 1.5]) {
		const round = rowCoverage(shorterBelow, vec2f(50.0 - d as float32, 9.5));
		const inner = rowCoverage(longerAbove, vec2f(50.0 + d as float32, -9.5));
		assert inner > 0.0 && round < 1.0;
		assert near(round + inner, 1.0);
	}
	assert rowCoverage(longerAbove, vec2f(53.5, -9.5)) == 0.0;
	for (let x: float32 = -45.0; x < 18.0; x += 1.0) {
		assert rowCoverage(shorterBelow, vec2f(x, 9.9)) == 1.0;
		assert rowCoverage(longerAbove, vec2f(x, -9.9)) == 1.0;
	}
	assert rowCoverage(shorterBelow, vec2f(-49.5, 9.5)) == 1.0;
	assert rowCoverage(shorterBelow, vec2f(-49.5, -9.5)) < 1.0;
}

test "a selected row whose neighbour does not reach it keeps its own four corners" {
	const alone = vec4f(0.0);
	const apart = vec4f(120.0, 40.0, -90.0, 60.0);
	for (const x of [-50.5, -49.5, -48.5, 0.5, 48.5, 49.5, 50.5]) {
		for (const y of [-9.5, -8.5, 0.5, 8.5, 9.5]) {
			const p = vec2f(x as float32, y as float32);
			assert rowCoverage(apart, p) == rowCoverage(alone, p);
		}
	}
}
