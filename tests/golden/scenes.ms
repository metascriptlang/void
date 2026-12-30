// The builders behind tests/golden/table.ms. One function per row, in the table's order;
// `sceneBuilders()` returns them in that order and the runner refuses to start if the two
// lengths disagree — the renderer form of rexa's "the command table agrees with the parser"
// cross-check (docs/TESTING.md, "Distrust the harness before the engine").
//
// A golden records what the renderer DOES, not what it should do. Several builders below
// draw a known defect on purpose, so that the commit which fixes the defect has to
// regenerate exactly that group and nothing else.

import { NodeRef, Scene2D, TileCell, shaderFilter } from "../../src/void2d/node";
import { shader2d } from "../../src/void2d/appShader";
import { PixelColor } from "../../src/void2d/shader2d";
import { Sampler, Texture2d, Vec4f, vec2f, vec4f, textureSample } from "../../src/shader/std";
import { uniformSize, writeUniform } from "../../src/shader/uniform";
import { zeroFloats } from "../../src/void2d/zeros";
import { Align, TextRun, Truncate, UnderlineStyle } from "../../src/void2d/textLayout";
import { TextDirection } from "../../src/void2d/textDirection";
import {
	addFont, addFallbackFont, registerFace, resolveFont, Font, FontId, FontStyle, FontFeature,
	SizeAdjust, DEFAULT_FONT, fontFace,
} from "../../src/void2d/font";
import { faceMetrics } from "../../src/void2d/face";
when (voidSprites) {
	import { spriteCellFor } from "../../src/void2d/font";
}
import {
	BoxStyle, BoxShadow, CornerRadii, BorderWidths, linearFill, slashFill,
	checkerFill, ditheredFill, castShadows,
} from "../../src/void2d/boxStyle";
import {
	fillRoundedRect,
	strokeRect,
	fillEllipse,
	fillPie,
	fillRing,
	fillPolygon,
	strokePoly,
	cubicBezier,
	fillGradientRect,
	fillGradientRectOklab,
	fillGradientRectStops,
	fillRadialGradient,
	fillSlashRect,
	fillCheckerRect,
} from "../../src/void2d/graphics";
import { GradientSpace } from "../../src/void2d/gradient";
import {
	Paint, PictureRecorder, StrokeCap, StrokeJoin, StrokeStyle, GradientStop, setMatrix, moveTo,
	lineTo, cubicTo, close, drawPath, finish, linear, radial, solid, solidLine,
} from "../../src/void2d/pictureData";
import { picture } from "../../src/void2d/picture";
import { FillRule } from "../../src/void2d/fillTessellator";
import { colorMatrixGrayscale } from "../../src/void2d/effect";
import { ObjectFit, imageStyle } from "../../src/void2d/imageStyle";
import { add, setScaleMode, addView, setViewport, setLayers } from "../../src/void2d/scene";
import { textBox } from "../../src/void2d/render";
import { IconId, registerIcon } from "../../src/void2d/icon";
when (voidProfiler) {
	import { OverlayMode } from "../../src/void2d/profiler";
	import {
		profilerOverlayFeed,
		profilerOverlaySetMode,
	} from "../../src/void2d/profilerOverlay";
	import { fixtureProfiler, FIXTURE_BACKEND } from "../harness/profilerFixture";
}
import {
	Bounds2D,
	Tile,
	Vec2,
	Color,
	rgba,
	tile,
	sub,
	flipX,
	flipY,
	setCenterRatio,
	vec2,
	Smooth,
	blurFilter,
	glowFilter,
	dropShadowFilter,
	whiteTile,
	ScaleMode,
	Transform2D,
	TextureSource,
} from "../../src/void2d/types";
import { BlendMode } from "../../src/gpu/state";
import { makeImage, makeView } from "../../src/host/gpu";
import {
	HARNESS_CLEAR_R,
	HARNESS_CLEAR_G,
	HARNESS_CLEAR_B,
	HARNESS_FILL_R,
	HARNESS_FILL_G,
	HARNESS_FILL_B,
	HARNESS_RECT_X,
	HARNESS_RECT_Y,
	HARNESS_RECT_W,
	HARNESS_RECT_H,
	AA_BOX_W, AA_BOX_H, AA_BOX_X, AA_BOX_Y, AA_BOX_PIVOT_X, AA_BOX_PIVOT_Y,
	AA_BOX_ROTATION, AA_BOX_ALPHA,
	AA_BOX_FILL_R, AA_BOX_FILL_G, AA_BOX_FILL_B,
	AA_BOX_BG_R, AA_BOX_BG_G, AA_BOX_BG_B,
	aaNonUniformCases,
	SUBPIXEL_BLOCK, SUBPIXEL_ACROSS_X, SUBPIXEL_ACROSS_Y, SUBPIXEL_DOWN_X, SUBPIXEL_DOWN_Y,
	SUBPIXEL_LENGTH, SUBPIXEL_STEP, SUBPIXEL_DISC_X, SUBPIXEL_DISC_Y, SUBPIXEL_DISC_STEP,
	subpixelThicknesses, subpixelRadii,
	FILTERED_TEXT_X, FILTERED_TEXT_Y, FILTERED_TEXT_SHIFT,
	CARET_TEXT, CARET_SIZE, CARET_X, CARET_Y, CARET_SELECTION_START, CARET_SELECTION_LENGTH,
	CARET_SELECTION_R, CARET_SELECTION_G, CARET_SELECTION_B, CARET_SELECTION_A,
	LANES_X, LANES_Y, LANES_W, LANES_SHIFT,
	PREMULTIPLIED_X, PREMULTIPLIED_Y, PREMULTIPLIED_SIZE, PREMULTIPLIED_SHIFT,
	PREMULTIPLIED_ROW_STEP,
	MANY_TARGETS_COUNT, MANY_TARGETS_COLUMNS, MANY_TARGETS_STEP, MANY_TARGETS_ORIGIN,
	EFFECT_UI_SHIFT,
	LIGATURE_TEXT, LIGATURE_SIZE, LIGATURE_X, LIGATURE_Y, LIGATURE_STEP,
	COLOUR_EMOJI_X, COLOUR_EMOJI_Y, COLOUR_EMOJI_STEP,
	SdfLabelCase, sdfLabelCases,
	SDF_ROTATED_SCENE, SDF_ZOOM_SCENE, SDF_SCALE_DOWN_SCENE,
	SDF_EFFECT_SHIFT, SDF_EFFECT_TEXT, SDF_EFFECT_SIZE, SDF_EFFECT_X, SDF_EFFECT_Y,
	SDF_EFFECT_ROTATION, SDF_EFFECT_ADD_Y, SDF_TEXT_R, SDF_TEXT_G, SDF_TEXT_B,
	OUTLINE_EFFECT_SHIFT, OUTLINE_INK_R, OUTLINE_INK_G, OUTLINE_INK_B, OUTLINE_SDF_WIDTH,
	OUTLINE_BG_R, OUTLINE_BG_G, OUTLINE_BG_B,
	OUTLINE_SDF_ROTATED_SCENE, OUTLINE_SDF_ZOOM_SCENE, OUTLINE_SDF_SCALE_DOWN_SCENE,
	OUTLINE_SDF_SEAM_SCENE, outlineSdfLabelCases,
} from "./table";
import { Texture, TextureError } from "../../src/gpu/texture";
import { decodeAnimation } from "../../src/assets/image";
import { loadImageFile } from "../../src/assets/imageFile";
import { GifFrame, animatedGif } from "../../src/test/imageBytes";
import { AnimationSheet, uploadAnimation, animation } from "../../src/void2d/animation";
import { ImageId, NO_VIEW } from "../../src/gpu/handles";

const DARK: Color = { r: 0.08, g: 0.09, b: 0.12, a: 1.0 };
const LIGHT: Color = { r: 0.90, g: 0.91, b: 0.94, a: 1.0 };

// assets/test.png as a sheet, loaded at most once per process.
let sheetTile: Tile = whiteTile(0.0, 0.0);
let sheetLoaded: boolean = false;

function sheet(): Tile {
	if (!sheetLoaded) {
		const loaded = loadImageFile("assets/test.png");
		const w: int32 = loaded.width;
		const h: int32 = loaded.height;
		const image: ImageId = makeImage(loaded.pixels as Readonly<Span<uint32>>, w, h);
		sheetTile = tile(Texture.adopt(image, makeView(image), w, h), w as float32, h as float32);
		sheetLoaded = true;
	}
	return sheetTile;
}

// ===== harness/ — the hand-computed scene; see table.ms for why its colours are what
// they are, and for the constants the comparator predicts it from =====

function byteColor(r: int32, g: int32, b: int32): Color {
	return rgba((r as float32) / 255.0, (g as float32) / 255.0, (b as float32) / 255.0, 1.0);
}

function harnessSolid(): Scene2D {
	const s = Scene2D.create(byteColor(HARNESS_CLEAR_R, HARNESS_CLEAR_G, HARNESS_CLEAR_B));
	s.add(s.rect(
		HARNESS_RECT_W as float32,
		HARNESS_RECT_H as float32,
		byteColor(HARNESS_FILL_R, HARNESS_FILL_G, HARNESS_FILL_B),
	).at(HARNESS_RECT_X as float32, HARNESS_RECT_Y as float32));
	return s;
}

// ===== prim/ =====

function primRoundedRect(): Scene2D {
	const s = Scene2D.create(DARK);
	const g = s.graphics().at(12.0, 12.0);
	g.fillRoundedRect(0.0, 0.0, 100.0, 60.0, 0.0, rgba(0.30, 0.55, 0.85, 1.0));
	g.fillRoundedRect(116.0, 0.0, 100.0, 60.0, 12.0, rgba(0.30, 0.55, 0.85, 1.0));
	g.fillRoundedRect(0.0, 72.0, 100.0, 60.0, 30.0, rgba(0.85, 0.55, 0.30, 1.0));
	g.fillRoundedRect(116.0, 72.0, 100.0, 60.0, 4.5, rgba(0.85, 0.55, 0.30, 1.0));
	s.add(g);
	return s;
}

function primStrokeRect(): Scene2D {
	const s = Scene2D.create(DARK);
	const g = s.graphics().at(12.0, 12.0);
	g.strokeRect(0.0, 0.0, 100.0, 60.0, 1.0, rgba(0.92, 0.95, 1.0, 1.0));
	g.strokeRect(116.0, 0.0, 100.0, 60.0, 4.0, rgba(0.92, 0.95, 1.0, 1.0));
	g.strokeRect(0.0, 72.0, 100.0, 60.0, 9.0, rgba(0.45, 0.85, 0.60, 1.0));
	g.strokeRect(116.0, 72.0, 100.0, 60.0, 0.5, rgba(0.45, 0.85, 0.60, 1.0));
	s.add(g);
	return s;
}

function primEllipsePieRing(): Scene2D {
	const s = Scene2D.create(DARK);
	const g = s.graphics();
	g.fillEllipse(56.0, 56.0, 44.0, 28.0, rgba(0.95, 0.75, 0.25, 1.0));
	g.fillPie(160.0, 56.0, 44.0, 0.0, 4.2, rgba(0.85, 0.40, 0.55, 1.0));
	g.fillRing(108.0, 124.0, 44.0, 25.0, -1.2, 4.5, rgba(0.45, 0.80, 0.55, 1.0));
	s.add(g);
	return s;
}

function primPolygonBezier(): Scene2D {
	const s = Scene2D.create(DARK);
	const g = s.graphics();
	const arrow: Vec2[] = [
		vec2(14.0, 30.0),
		vec2(60.0, 30.0),
		vec2(60.0, 8.0),
		vec2(104.0, 50.0),
		vec2(60.0, 92.0),
		vec2(60.0, 70.0),
		vec2(14.0, 70.0),
	];
	g.fillPolygon(arrow, rgba(0.62, 0.50, 0.92, 1.0));
	const curve: Vec2[] = cubicBezier(
		vec2(120.0, 30.0),
		vec2(160.0, 0.0),
		vec2(180.0, 96.0),
		vec2(230.0, 60.0),
		32,
	);
	g.strokePoly(curve, 5.0, rgba(0.40, 0.75, 1.0, 1.0), false);
	const closed: Vec2[] = [
		vec2(140.0, 110.0),
		vec2(200.0, 110.0),
		vec2(220.0, 148.0),
		vec2(120.0, 148.0),
	];
	g.strokePoly(closed, 3.0, rgba(0.95, 0.60, 0.40, 1.0), true);
	s.add(g);
	return s;
}

// Horizontal, vertical and low-contrast bands pin per-pixel interpolation and dithering.
function primGradientLinear(): Scene2D {
	const s = Scene2D.create(DARK);
	const g = s.graphics().at(12.0, 12.0);
	g.fillGradientRect(0.0, 0.0, 100.0, 60.0, rgba(0.20, 0.45, 0.95, 1.0), rgba(0.95, 0.30, 0.55, 1.0),
		0.0);
	g.fillGradientRect(116.0, 0.0, 100.0, 60.0, rgba(0.15, 0.75, 0.55, 1.0),
		rgba(0.98, 0.85, 0.25, 1.0), 1.5708);
	g.fillGradientRect(0.0, 72.0, 216.0, 60.0, rgba(0.02, 0.02, 0.03, 1.0),
		rgba(0.14, 0.14, 0.16, 1.0), 0.0);
	s.add(g);
	return s;
}

function primGradientRadial(): Scene2D {
	const s = Scene2D.create(DARK);
	const g = s.graphics();
	g.fillRadialGradient(72.0, 80.0, 60.0, rgba(1.0, 1.0, 1.0, 1.0), rgba(0.30, 0.15, 0.60, 1.0));
	g.fillRadialGradient(186.0, 80.0, 52.0, rgba(0.98, 0.85, 0.25, 1.0), rgba(0.98, 0.85, 0.25, 0.0));
	s.add(g);
	return s;
}
function pictureCircle(r: PictureRecorder, cx: float32, cy: float32, radius: float32): void {
	const k: float32 = 0.5522847 * radius;
	r.moveTo(cx + radius, cy);
	r.cubicTo(cx + radius, cy + k, cx + k, cy + radius, cx, cy + radius);
	r.cubicTo(cx - k, cy + radius, cx - radius, cy + k, cx - radius, cy);
	r.cubicTo(cx - radius, cy - k, cx - k, cy - radius, cx, cy - radius);
	r.cubicTo(cx + k, cy - radius, cx + radius, cy - k, cx + radius, cy);
	r.close();
}

// A picture's n-stop gradients: a turned four-stop linear with a hard stop, a focal radial, a
// gradient stroke and a radial fading to transparent, as an SVG's <linearGradient> and
// <radialGradient> reach them.
function primPictureGradient(): Scene2D {
	const s = Scene2D.create(DARK);
	const unit: Transform2D = { a: 1.0, b: 0.0, c: 0.0, d: 1.0, tx: 0.0, ty: 0.0 };
	const turned: Transform2D = { a: 0.8, b: 0.6, c: -0.6, d: 0.8, tx: 20.0, ty: 0.0 };
	const r = PictureRecorder.create();
	const bands: GradientStop[] = [
		{ offset: 0.0, color: rgba(0.95, 0.20, 0.25, 1.0) },
		{ offset: 0.3, color: rgba(0.98, 0.85, 0.25, 1.0) },
		{ offset: 0.5, color: rgba(0.20, 0.80, 0.45, 1.0) },
		{ offset: 0.5, color: rgba(0.20, 0.45, 0.95, 1.0) },
		{ offset: 1.0, color: rgba(1.0, 1.0, 1.0, 1.0) },
	];
	r.setMatrix(1.0, 0.0, 0.0, 1.0, 12.0, 12.0);
	r.moveTo(0.0, 0.0);
	r.lineTo(180.0, 0.0);
	r.lineTo(180.0, 90.0);
	r.lineTo(0.0, 90.0);
	r.close();
	r.drawPath(Paint.linear(turned, 0.0, 0.0, 150.0, 0.0, bands),
		null, FillRule.NonZero, StrokeStyle.solidLine(1.0));
	const glow: GradientStop[] = [
		{ offset: 0.0, color: rgba(1.0, 1.0, 1.0, 1.0) },
		{ offset: 0.45, color: rgba(0.98, 0.60, 0.20, 1.0) },
		{ offset: 1.0, color: rgba(0.30, 0.15, 0.60, 1.0) },
	];
	pictureCircle(r, 250.0, 56.0, 50.0);
	r.drawPath(Paint.radial(unit, 250.0, 56.0, 50.0, 272.0, 40.0, glow), null, FillRule.NonZero,
		StrokeStyle.solidLine(1.0));
	const line: GradientStop[] = [
		{ offset: 0.0, color: rgba(0.15, 0.75, 0.55, 1.0) },
		{ offset: 1.0, color: rgba(0.95, 0.30, 0.55, 1.0) },
	];
	r.moveTo(0.0, 130.0);
	r.cubicTo(60.0, 90.0, 120.0, 190.0, 180.0, 130.0);
	r.drawPath(null, Paint.linear(unit, 0.0, 0.0, 180.0, 0.0, line), FillRule.NonZero,
		{ ...StrokeStyle.solidLine(10.0), cap: StrokeCap.Round, join: StrokeJoin.Round });
	const dot: GradientStop[] = [
		{ offset: 0.0, color: rgba(0.98, 0.85, 0.25, 1.0) },
		{ offset: 1.0, color: rgba(0.98, 0.85, 0.25, 0.0) },
	];
	pictureCircle(r, 250.0, 160.0, 40.0);
	r.drawPath(Paint.radial(unit, 250.0, 160.0, 40.0, 250.0, 160.0, dot), null, FillRule.NonZero,
		StrokeStyle.solidLine(1.0));
	s.add(s.picture(r.finish(), 320.0, 220.0));
	return s;
}

function primGradientOklab(): Scene2D {
	const s = Scene2D.create(DARK);
	const g = s.graphics().at(42.0, 44.0);
	g.setPivot(112.0, 54.0);
	g.setRotation(0.22);
	g.setAlpha(0.82);
	g.fillGradientRect(0.0, 0.0, 224.0, 44.0,
		rgba(1.0, 0.0, 0.0, 1.0), rgba(0.0, 0.0, 1.0, 1.0), 0.0);
	g.fillGradientRectOklab(0.0, 64.0, 224.0, 44.0,
		rgba(1.0, 0.0, 0.0, 1.0), rgba(0.0, 0.0, 1.0, 1.0), 0.0);
	s.add(g);
	return s;
}

function primGradientMultiStop(): Scene2D {
	const s = Scene2D.create(DARK);
	const g = s.graphics().at(20.0, 30.0);
	g.fillGradientRectStops(0.0, 0.0, 280.0, 70.0,
		rgba(0.08, 0.20, 0.80, 1.0), rgba(0.95, 0.25, 0.18, 0.75),
		rgba(0.95, 0.90, 0.15, 1.0), 0.32, 0.0, GradientSpace.Srgb);
	g.fillGradientRectStops(0.0, 92.0, 280.0, 70.0,
		rgba(0.05, 0.65, 0.55, 1.0), rgba(0.70, 0.20, 0.90, 0.8),
		rgba(0.95, 0.65, 0.10, 1.0), 0.68, 0.0, GradientSpace.Oklab);
	s.add(g);
	return s;
}

function primDitherBand(): Scene2D {
	const s = Scene2D.create(rgba(0.025, 0.025, 0.03, 1.0));
	const g = s.graphics().at(16.0, 28.0);
	g.fillGradientRect(0.0, 0.0, 288.0, 150.0,
		rgba(0.075, 0.08, 0.095, 1.0), rgba(0.14, 0.15, 0.17, 1.0), 0.0);
	s.add(g);
	return s;
}

function primPatterns(): Scene2D {
	const s = Scene2D.create(DARK);
	const g = s.graphics().at(20.0, 28.0);
	g.fillSlashRect(0.0, 0.0, 130.0, 160.0,
		rgba(0.12, 0.16, 0.22, 1.0), rgba(0.35, 0.72, 0.92, 1.0), 14.0, 5.0);
	g.fillCheckerRect(150.0, 0.0, 130.0, 160.0,
		rgba(0.16, 0.17, 0.20, 1.0), rgba(0.82, 0.84, 0.88, 1.0), 16.0);
	s.add(g);
	return s;
}
function primTextModes(): Scene2D {
	const s = Scene2D.create(DARK);
	const modes = s.group().at(46.0, 30.0);
	modes.setRotation(0.12);
	modes.setAlpha(0.84);
	modes.addChild(s.underline(190.0, 2.0, rgba(0.95, 0.72, 0.25, 1.0), false).at(0.0, 0.0));
	modes.addChild(s.underline(216.0, 3.0, rgba(0.35, 0.78, 1.0, 1.0), true).at(0.0, 18.0));
	modes.addChild(s.selection(160.0, 22.0, rgba(0.38, 0.55, 1.0, 0.72),
		0.0, 0.0, 32.0, 210.0).at(0.0, 54.0));
	modes.addChild(s.selection(210.0, 22.0, rgba(0.38, 0.55, 1.0, 0.72),
		-32.0, 160.0, -20.0, 130.0).at(32.0, 76.0));
	modes.addChild(s.selection(130.0, 22.0, rgba(0.38, 0.55, 1.0, 0.72),
		20.0, 210.0, 0.0, 0.0).at(12.0, 98.0));
	s.add(modes);
	return s;
}


// ===== xform/ =====

function card(s: Scene2D, w: float32, h: float32): NodeRef {
	const g = s.graphics();
	g.fillRoundedRect(0.0, 0.0, w, h, 10.0, rgba(0.30, 0.55, 0.85, 1.0));
	g.strokeRect(0.0, 0.0, w, h, 2.0, rgba(0.92, 0.95, 1.0, 1.0));
	return g;
}

// The box mode's own scene, and the only golden a second tier recomputes from geometry
// (tests/oracle/captureCheck.ms). One rect, nothing else in the frame, so every non-background
// pixel is attributable: rotated 37 degrees and at alpha 0.5, which is B6's rule that a new
// mode gets a golden off the default axis rather than one that cannot be wrong.
//
// The numbers live in table.ms, not here, because the oracle needs the same ones and a
// geometry copied into two files is a geometry with two definitions.
function primAaRotatedBox(): Scene2D {
	const s = Scene2D.create(rgba(AA_BOX_BG_R, AA_BOX_BG_G, AA_BOX_BG_B, 1.0));
	const box = s.rect(AA_BOX_W, AA_BOX_H,
		rgba(AA_BOX_FILL_R, AA_BOX_FILL_G, AA_BOX_FILL_B, 1.0)).at(AA_BOX_X, AA_BOX_Y);
	box.setPivot(AA_BOX_PIVOT_X, AA_BOX_PIVOT_Y);
	box.setRotation(AA_BOX_ROTATION);
	box.setAlpha(AA_BOX_ALPHA);
	s.add(box);
	return s;
}

function primAaGraphics(): Scene2D {
	const s = Scene2D.create(rgba(AA_BOX_BG_R, AA_BOX_BG_G, AA_BOX_BG_B, 1.0));
	const g = s.graphics().at(AA_BOX_X, AA_BOX_Y);
	g.fillRect(-AA_BOX_PIVOT_X, -AA_BOX_PIVOT_Y, AA_BOX_W, AA_BOX_H,
		rgba(AA_BOX_FILL_R, AA_BOX_FILL_G, AA_BOX_FILL_B, 1.0));
	g.setRotation(AA_BOX_ROTATION);
	g.setAlpha(AA_BOX_ALPHA);
	s.add(g);
	return s;
}

function primSubpixelFill(): Scene2D {
	const s = Scene2D.create(rgba(AA_BOX_BG_R, AA_BOX_BG_G, AA_BOX_BG_B, 1.0));
	const fill = rgba(AA_BOX_FILL_R, AA_BOX_FILL_G, AA_BOX_FILL_B, 1.0);
	const g = s.graphics();
	g.fillRect(8.0, 8.0, SUBPIXEL_BLOCK, SUBPIXEL_BLOCK, fill);
	const thick = subpixelThicknesses();
	for (let i: int32 = 0; i < (thick.length as int32); i++) {
		const step: float32 = SUBPIXEL_STEP * (i as float32);
		g.fillRect(SUBPIXEL_ACROSS_X, SUBPIXEL_ACROSS_Y + step, SUBPIXEL_LENGTH, thick[i], fill);
		g.fillRect(SUBPIXEL_DOWN_X + step, SUBPIXEL_DOWN_Y, thick[i], SUBPIXEL_LENGTH, fill);
	}
	const radii = subpixelRadii();
	for (let i: int32 = 0; i < (radii.length as int32); i++) {
		const x: float32 = SUBPIXEL_DISC_X + SUBPIXEL_DISC_STEP * (i as float32);
		g.fillCircle(x, SUBPIXEL_DISC_Y, radii[i], fill);
	}
	s.add(g);
	return s;
}

function primAaNonUniformBox(): Scene2D {
	const s = Scene2D.create(rgba(AA_BOX_BG_R, AA_BOX_BG_G, AA_BOX_BG_B, 1.0));
	const cases = aaNonUniformCases();
	for (let i: int32 = 0; i < (cases.length as int32); i++) {
		const box = s.rect(cases[i].w, cases[i].h,
			rgba(AA_BOX_FILL_R, AA_BOX_FILL_G, AA_BOX_FILL_B, 1.0)).at(cases[i].x, cases[i].y);
		box.setScaleX(cases[i].scaleX);
		box.setScaleY(cases[i].scaleY);
		box.setRotation(cases[i].rotation);
		s.add(box);
	}
	return s;
}

// a * b, 4x4 column-major as CSS matrix3d lists them.
function cssMul(a: float64[], b: float64[]): float64[] {
	const out: float64[] = [];
	for (let col: int32 = 0; col < 4; col++) {
		for (let row: int32 = 0; row < 4; row++) {
			let sum: float64 = 0.0;
			for (let k: int32 = 0; k < 4; k++) { sum += a[k * 4 + row] * b[col * 4 + k]; }
			out.push(sum);
		}
	}
	return out;
}

// perspective(depth) rotateX(ax) rotateY(ay) about the centre of a w x h box, as Neon composes it.
function cssTilt(w: float64, h: float64, depth: float64, ax: float64, ay: float64): float64[] {
	const toCentre: float64[] = [
		1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, w / 2.0, h / 2.0, 0.0, 1.0,
	];
	const fromCentre: float64[] = [
		1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, -w / 2.0, -h / 2.0, 0.0, 1.0,
	];
	const perspective: float64[] = [
		1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, -1.0 / depth, 0.0, 0.0, 0.0, 1.0,
	];
	const cx: float64 = Math.cos(ax);
	const sx: float64 = Math.sin(ax);
	const rotateX: float64[] = [1.0, 0.0, 0.0, 0.0, 0.0, cx, sx, 0.0, 0.0, -sx, cx, 0.0, 0.0, 0.0, 0.0, 1.0];
	const cy: float64 = Math.cos(ay);
	const sy: float64 = Math.sin(ay);
	const rotateY: float64[] = [cy, 0.0, -sy, 0.0, 0.0, 1.0, 0.0, 0.0, sy, 0.0, cy, 0.0, 0.0, 0.0, 0.0, 1.0];
	return cssMul(cssMul(toCentre, cssMul(perspective, cssMul(rotateX, rotateY))), fromCentre);
}

// Two cards through CSS 3D transforms: halves and evenly spaced stripes, whose spacing narrows
// toward the far edge only when uv interpolates perspective-correct, and a second card under a glow
// at alpha 0.8, whose silhouette composites through the same homography as its sharp copy.
function primPerspectiveCard(): Scene2D {
	const s = Scene2D.create(DARK);
	const card = s.group().at(14.0, 22.0);
	card.addChild(s.rect(70.0, 96.0, rgba(0.86, 0.24, 0.22, 1.0)));
	card.addChild(s.rect(70.0, 96.0, rgba(0.20, 0.36, 0.86, 1.0)).at(70.0, 0.0));
	for (let k: int32 = 1; k < 10; k++) {
		card.addChild(s.rect(2.0, 96.0, rgba(0.96, 0.96, 0.92, 1.0)).at((k * 14 - 1) as float32, 0.0));
	}
	s.add(card);
	card.setTransform3d(cssTilt(140.0, 96.0, 300.0, 0.0, 35.0 * Math.PI / 180.0));
	const glowing = s.group().at(178.0, 30.0);
	glowing.addChild(s.rect(56.0, 76.0, rgba(0.95, 0.78, 0.30, 1.0)));
	glowing.addChild(s.rect(24.0, 24.0, rgba(0.15, 0.55, 0.35, 1.0)).at(16.0, 26.0));
	glowing.setAlpha(0.8);
	glowing.setFilter(glowFilter(rgba(1.0, 0.55, 0.20, 1.0), 6.0, 1.6));
	s.add(glowing);
	glowing.setTransform3d(cssTilt(56.0, 76.0, 300.0, 30.0 * Math.PI / 180.0, -20.0 * Math.PI / 180.0));
	return s;
}

function primPerCornerRadii(): Scene2D {
	const s = Scene2D.create(DARK);
	const box = s.rect(150.0, 88.0, rgba(0.28, 0.58, 0.90, 1.0)).at(128.0, 100.0);
	box.setPivot(75.0, 44.0);
	box.setRotation(0.31);
	box.setAlpha(0.78);
	box.setBoxStyle(BoxStyle.create(
		{ topLeft: 4.0, topRight: 14.0, bottomRight: 28.0, bottomLeft: 40.0 },
		BorderWidths.uniform(3.0),
		rgba(0.94, 0.96, 1.0, 1.0),
	));
	s.add(box);
	return s;
}

function primPerSideBorders(): Scene2D {
	const s = Scene2D.create(DARK);
	const box = s.rect(150.0, 88.0, rgba(0.30, 0.72, 0.48, 1.0)).at(128.0, 100.0);
	box.setPivot(75.0, 44.0);
	box.setRotation(-0.27);
	box.setAlpha(0.74);
	box.setBoxStyle(BoxStyle.create(
		CornerRadii.uniform(18.0),
		{ left: 0.2, top: 6.0, right: 10.0, bottom: 14.0 },
		rgba(0.98, 0.65, 0.24, 1.0),
	));
	s.add(box);
	return s;
}

function primDashedBorder(): Scene2D {
	const s = Scene2D.create(DARK);
	const rounded = s.rect(150.0, 88.0, rgba(0.20, 0.34, 0.52, 0.92)).at(128.0, 64.0);
	rounded.setPivot(75.0, 44.0);
	rounded.setRotation(0.24);
	rounded.setBoxStyle(BoxStyle.create(
		{ topLeft: 8.0, topRight: 24.0, bottomRight: 36.0, bottomLeft: 16.0 },
		{ left: 3.0, top: 5.0, right: 8.0, bottom: 4.0 },
		rgba(0.98, 0.65, 0.24, 1.0),
	).dashed());
	s.add(rounded);
	const shadowed = s.rect(116.0, 58.0, rgba(0.30, 0.72, 0.48, 0.9)).at(40.0, 168.0);
	shadowed.setBoxStyle(BoxStyle.create(
		CornerRadii.uniform(14.0),
		BorderWidths.uniform(4.0),
		rgba(0.94, 0.96, 1.0, 1.0),
	).dashed().castShadow(rgba(0.01, 0.01, 0.06, 0.6), 6.0, 7.0, 8.0));
	s.add(shadowed);
	const square = s.rect(112.0, 58.0, rgba(0.42, 0.24, 0.62, 0.9)).at(184.0, 172.0);
	square.setBoxStyle(BoxStyle.create(
		CornerRadii.uniform(0.0),
		{ left: 2.0, top: 5.0, right: 8.0, bottom: 3.0 },
		rgba(0.92, 0.95, 1.0, 1.0),
	).dashed());
	s.add(square);
	return s;
}

// Large boxes with an edge and no fill, over colours that show anything drawn inside them.
function primOutlines(): Scene2D {
	const s = Scene2D.create(DARK);
	const clear = rgba(0.0, 0.0, 0.0, 0.0);
	s.add(s.rect(256.0, 200.0, rgba(1.0, 1.0, 1.0, 1.0))).setBoxStyle(BoxStyle.create(
		CornerRadii.uniform(0.0), BorderWidths.uniform(0.0), clear,
	).checkerFill(rgba(0.20, 0.34, 0.52, 1.0), rgba(0.42, 0.24, 0.62, 1.0), 9.0));
	s.add(s.rect(230.0, 170.0, clear).at(12.3, 10.6)).setBoxStyle(BoxStyle.create(
		{ topLeft: 10.0, topRight: 24.0, bottomRight: 40.0, bottomLeft: 0.0 },
		{ left: 1.0, top: 2.0, right: 3.0, bottom: 4.0 },
		rgba(0.98, 0.65, 0.24, 0.7),
	));
	s.add(s.rect(200.0, 146.0, clear).at(28.0, 24.0)).setBoxStyle(BoxStyle.create(
		CornerRadii.uniform(14.0), BorderWidths.uniform(3.0), rgba(0.94, 0.96, 1.0, 1.0),
	).dashed());
	const clip = s.mask(150.0, 140.0).at(60.0, 34.0);
	clip.addChild(s.rect(220.0, 130.0, clear).at(-30.0, 20.0).setBoxStyle(BoxStyle.create(
		CornerRadii.uniform(8.0), BorderWidths.uniform(2.0), rgba(0.30, 0.92, 0.48, 1.0),
	)));
	s.add(clip);
	s.add(s.rect(300.0, 110.0, clear).at(-60.0, 72.0)).setBoxStyle(BoxStyle.create(
		CornerRadii.uniform(30.0), BorderWidths.uniform(1.0), rgba(1.0, 0.3, 0.3, 1.0),
	));
	return s;
}

function primCardWithLabel(): Scene2D {
	const s = Scene2D.create(DARK);
	const card = s.rect(220.0, 96.0, rgba(0.20, 0.34, 0.52, 0.92)).at(56.0, 66.0);
	card.setPivot(110.0, 48.0);
	card.setRotation(0.27);
	card.setAlpha(0.9);
	card.setBoxStyle(BoxStyle.create(
		{ topLeft: 18.0, topRight: 6.0, bottomRight: 14.0, bottomLeft: 4.0 },
		BorderWidths.uniform(2.5),
		rgba(0.92, 0.95, 1.0, 1.0),
	));
	s.add(card);
	const text = s.label("card + label, one run", 17.0, rgba(0.93, 0.96, 1.0, 1.0)).at(64.0, 96.0);
	text.setAlpha(0.85);
	s.add(text);
	const small = s.label("rotated", 13.0, rgba(0.98, 0.65, 0.24, 1.0)).at(150.0, 40.0);
	small.setRotation(0.41);
	small.setAlpha(0.7);
	s.add(small);
	return s;
}

function primDropShadow(): Scene2D {
	const s = Scene2D.create(DARK);
	const box = s.rect(150.0, 88.0, rgba(0.28, 0.58, 0.90, 1.0)).at(140.0, 92.0);
	box.setPivot(75.0, 44.0);
	box.setRotation(0.31);
	box.setAlpha(0.88);
	box.setBoxStyle(BoxStyle.create(
		{ topLeft: 4.0, topRight: 14.0, bottomRight: 28.0, bottomLeft: 40.0 },
		BorderWidths.uniform(2.0),
		rgba(0.94, 0.96, 1.0, 1.0),
	).castShadow(rgba(0.01, 0.01, 0.06, 0.55), 9.0, 7.0, 10.0));
	s.add(box);
	const hard = s.rect(56.0, 32.0, rgba(0.30, 0.72, 0.48, 1.0)).at(16.0, 8.0);
	hard.setBoxStyle(BoxStyle.create(
		CornerRadii.uniform(8.0),
		BorderWidths.uniform(0.0),
		rgba(0.0, 0.0, 0.0, 0.0),
	).castShadow(rgba(0.0, 0.0, 0.03, 0.8), 0.0, 5.0, 4.0));
	s.add(hard);
	return s;
}

function primInsetShadow(): Scene2D {
	const s = Scene2D.create(DARK);
	const well = s.rect(180.0, 110.0, rgba(0.88, 0.90, 0.95, 1.0)).at(70.0, 60.0);
	well.setBoxStyle(BoxStyle.create(
		CornerRadii.uniform(16.0),
		BorderWidths.uniform(0.0),
		rgba(0.0, 0.0, 0.0, 0.0),
	).castInsetShadow(rgba(0.04, 0.05, 0.12, 0.7), 12.0));
	s.add(well);
	const pill = s.rect(120.0, 56.0, rgba(0.82, 0.88, 1.0, 1.0)).at(100.0, 190.0);
	pill.setBoxStyle(BoxStyle.create(
		{ topLeft: 28.0, topRight: 28.0, bottomRight: 28.0, bottomLeft: 28.0 },
		BorderWidths.uniform(1.5),
		rgba(0.3, 0.5, 0.8, 1.0),
	).castInsetShadow(rgba(0.0, 0.0, 0.04, 0.55), 5.0));
	s.add(pill);
	return s;
}

// The judging scene for the shadow CAPTURE oracle: axis-aligned, uniform radius, dpi 1.0, so
// the kernel-integral truth is one Riemann sum per device pixel with no inverse affine. The
// offset (30, 22) leaves a band of penumbra outside the box on the right and bottom, and a
// full-coverage reference point at (212, 115) - outside the box, four sigma inside the
// shadow. The fill is opaque so under-box pixels read as fill and are skipped by geometry.
function primAaShadow(): Scene2D {
	const s = Scene2D.create(DARK);
	const box = s.rect(120.0, 70.0, rgba(0.30, 0.62, 0.92, 1.0)).at(90.0, 60.0);
	box.setBoxStyle(BoxStyle.create(
		CornerRadii.uniform(12.0),
		BorderWidths.uniform(0.0),
		rgba(0.0, 0.0, 0.0, 0.0),
	).castShadow(rgba(0.90, 0.45, 0.15, 0.85), 6.0, 30.0, 22.0));
	s.add(box);
	return s;
}

// P2's exit scene: a rounded, bordered, shadowed, translucent card is ONE instance. Its
// rotated Mask supplies the 37-degree world affine, so the corner AA, border width, shadow
// extent and exact clip planes are exercised together; the card's corners stay visible while
// the shadow crosses the Mask's right and bottom edges.
function primCardOneInstance(): Scene2D {
	const s = Scene2D.create(DARK);
	const clip = s.mask(190.0, 120.0).at(65.0, 85.0);
	clip.setPivot(95.0, 60.0);
	clip.setRotation(0.6458);
	const card = s.rect(180.0, 96.0, rgba(0.24, 0.44, 0.66, 0.82)).at(5.0, 8.0);
	card.setBoxStyle(BoxStyle.create(
		{ topLeft: 22.0, topRight: 8.0, bottomRight: 18.0, bottomLeft: 4.0 },
		{ left: 3.0, top: 1.5, right: 3.0, bottom: 1.5 },
		rgba(0.93, 0.95, 1.0, 1.0),
	).castShadow(rgba(0.01, 0.01, 0.05, 0.5), 8.0, 9.0, 12.0));
	clip.addChild(card);
	s.add(clip);
	return s;
}

function primBoxFills(): Scene2D {
	const s = Scene2D.create(DARK);
	const white = rgba(1.0, 1.0, 1.0, 1.0);
	const edge = rgba(0.93, 0.95, 1.0, 1.0);
	const card = (x: float32, y: float32, style: BoxStyle): NodeRef =>
		s.add(s.rect(90.0, 56.0, white).at(x, y)).setBoxStyle(style);
	const base = BoxStyle.create(CornerRadii.uniform(10.0), BorderWidths.uniform(1.5), edge);
	const amber = rgba(0.98, 0.70, 0.20, 1.0);
	const violet = rgba(0.35, 0.20, 0.85, 1.0);
	card(10.0, 10.0, base.linearFill(90.0, amber, 0.0, violet, 1.0, GradientSpace.Srgb));
	card(115.0, 10.0, base.linearFill(45.0, amber, 0.2, violet, 0.8, GradientSpace.Oklab)
		.ditheredFill());
	card(220.0, 10.0, base.slashFill(rgba(0.95, 0.35, 0.35, 0.9), rgba(0.15, 0.16, 0.2, 1.0),
		3.0, 4.0).dashed());
	card(10.0, 90.0, base.checkerFill(rgba(0.85, 0.86, 0.9, 1.0), rgba(0.55, 0.56, 0.6, 1.0), 6.0));
	card(115.0, 90.0, base.linearFill(180.0, rgba(0.2, 0.6, 0.9, 1.0), 0.0,
		rgba(0.1, 0.2, 0.4, 1.0), 1.0, GradientSpace.Oklab)
		.castShadow(rgba(0.0, 0.0, 0.05, 0.6), 6.0, 4.0, 6.0));
	card(220.0, 90.0, base.linearFill(0.0, amber, 0.0, violet, 1.0, GradientSpace.Srgb)
		.castInsetShadow(rgba(0.0, 0.0, 0.0, 0.7), 4.0));
	const turned = card(120.0, 170.0, base.linearFill(90.0, amber, 0.0, violet, 1.0,
		GradientSpace.Oklab));
	turned.setPivot(45.0, 28.0);
	turned.setRotation(0.35);
	turned.setAlpha(0.8);
	return s;
}

function primShadowStack(): Scene2D {
	const s = Scene2D.create(rgba(0.90, 0.91, 0.93, 1.0));
	const paper = rgba(1.0, 1.0, 1.0, 1.0);
	const edge = rgba(0.75, 0.78, 0.84, 1.0);
	const card = (x: float32, y: float32, style: BoxStyle): NodeRef =>
		s.add(s.rect(84.0, 56.0, paper).at(x, y)).setBoxStyle(style);
	const base = BoxStyle.create(CornerRadii.uniform(8.0), BorderWidths.uniform(1.0), edge);
	const elevation: BoxShadow[] = [
		{ color: rgba(0.0, 0.0, 0.0, 0.10), blur: 1.0, offsetX: 0.0, offsetY: 1.0, spread: 0.0,
			inset: false },
		{ color: rgba(0.0, 0.0, 0.0, 0.12), blur: 6.0, offsetX: 0.0, offsetY: 4.0, spread: -1.0,
			inset: false },
		{ color: rgba(0.0, 0.0, 0.0, 0.16), blur: 12.0, offsetX: 0.0, offsetY: 10.0, spread: -4.0,
			inset: false },
	];
	card(16.0, 16.0, base.castShadows(elevation));
	card(120.0, 16.0, base.castShadows([
		{ color: rgba(0.10, 0.30, 0.90, 0.5), blur: 0.0, offsetX: 0.0, offsetY: 0.0, spread: 3.0,
			inset: false },
	]));
	card(224.0, 16.0, base.castShadows([
		{ color: rgba(0.0, 0.0, 0.0, 0.25), blur: 4.0, offsetX: 2.0, offsetY: 3.0, spread: 0.0,
			inset: false },
		{ color: rgba(1.0, 1.0, 1.0, 0.9), blur: 0.0, offsetX: 0.0, offsetY: 1.0, spread: 0.0,
			inset: true },
	]));
	card(16.0, 120.0, base.castShadows([
		{ color: rgba(0.0, 0.0, 0.0, 0.45), blur: 3.0, offsetX: 0.0, offsetY: 2.0, spread: 2.0,
			inset: true },
	]));
	card(120.0, 120.0, BoxStyle.create(CornerRadii.uniform(8.0), BorderWidths.uniform(3.0),
		rgba(0.95, 0.45, 0.20, 1.0)).castInsetShadow(rgba(0.0, 0.0, 0.0, 0.6), 4.0));
	card(224.0, 120.0, base.linearFill(90.0, rgba(0.98, 0.70, 0.20, 1.0), 0.0,
		rgba(0.35, 0.20, 0.85, 1.0), 1.0, GradientSpace.Oklab).castShadows(elevation));
	return s;
}

function xformRotate(): Scene2D {
	const s = Scene2D.create(DARK);
	const upright = card(s, 56.0, 36.0).at(40.0, 44.0);
	const tilted = card(s, 56.0, 36.0).at(120.0, 44.0);
	tilted.setRotation(0.122173);
	const diagonal = card(s, 56.0, 36.0).at(200.0, 44.0);
	diagonal.setRotation(0.785398);
	const oblique = card(s, 56.0, 36.0).at(120.0, 120.0);
	oblique.setRotation(0.645772);
	s.add(upright);
	s.add(tilted);
	s.add(diagonal);
	s.add(oblique);
	return s;
}

function xformScale(): Scene2D {
	const s = Scene2D.create(DARK);
	const half = card(s, 56.0, 36.0).at(20.0, 60.0);
	half.setScaleX(0.5);
	half.setScaleY(0.5);
	const unit = card(s, 56.0, 36.0).at(70.0, 60.0);
	const double = card(s, 56.0, 36.0).at(140.0, 44.0);
	double.setScaleX(2.0);
	double.setScaleY(2.0);
	s.add(half);
	s.add(unit);
	s.add(double);
	return s;
}

// Both nodes have the same local geometry and pivot. The pivot now lives in the affine, so it
// moves Rect and Graphics content and their children by the same amount.
function xformPivot(): Scene2D {
	const s = Scene2D.create(DARK);
	const pivotedRect = s.rect(56.0, 36.0, rgba(0.30, 0.55, 0.85, 1.0)).at(70.0, 50.0);
	pivotedRect.setPivot(28.0, 18.0);
	pivotedRect.setRotation(0.5236);
	const pivotedCard = card(s, 56.0, 36.0).at(180.0, 50.0);
	pivotedCard.setPivot(28.0, 18.0);
	pivotedCard.setRotation(0.5236);
	s.add(pivotedRect);
	s.add(pivotedCard);
	return s;
}

function xformTilePivot(): Scene2D {
	const s = Scene2D.create(DARK);
	const source = sheet().sub(0.0, 0.0, 64.0, 64.0);
	const centered = s.sprite(source.center()).at(88.0, 90.0);
	centered.setRotation(0.5236);
	let biasedTile = source;
	setCenterRatio(biasedTile, 0.25, 0.75);
	const biased = s.sprite(biasedTile).at(224.0, 90.0);
	biased.setRotation(-0.5236);
	s.add(centered);
	s.add(biased);
	s.add(s.rect(4.0, 4.0, rgba(1.0, 0.35, 0.25, 1.0)).at(86.0, 88.0));
	s.add(s.rect(4.0, 4.0, rgba(1.0, 0.35, 0.25, 1.0)).at(222.0, 88.0));
	return s;
}

// The approximation VOID2D.md "Open" records: non-uniform scale on a rounded corner.
function xformNonUniform(): Scene2D {
	const s = Scene2D.create(DARK);
	const wide = card(s, 56.0, 36.0).at(20.0, 30.0);
	wide.setScaleX(3.0);
	const tall = card(s, 56.0, 36.0).at(20.0, 90.0);
	tall.setScaleY(2.0);
	const skewed = card(s, 56.0, 36.0).at(150.0, 90.0);
	skewed.setScaleX(2.0);
	skewed.setScaleY(0.5);
	skewed.setRotation(0.3491);
	s.add(wide);
	s.add(tall);
	s.add(skewed);
	return s;
}

// ===== snap/ =====

// Hairlines at three DPIs. The emitter rounds both edges on the active target's device grid;
// these one-, two- and half-logical-pixel strips make the DPI-dependent rounding visible
// instead of relying on the rasterizer to choose fractional coverage.
function snapHairlines(): Scene2D {
	const s = Scene2D.create(DARK);
	for (let i: int32 = 0; i < 8; i++) {
		s.add(s.rect(180.0, 1.0, LIGHT).at(14.0, 12.0 + (i as float32) * 9.0));
	}
	s.add(s.rect(1.0, 80.0, LIGHT).at(210.0, 12.0));
	s.add(s.rect(2.0, 80.0, LIGHT).at(216.0, 12.0));
	s.add(s.rect(0.5, 80.0, LIGHT).at(224.0, 12.0));
	return s;
}

// A 7-logical-pixel box split in two at a moving fraction. Complementary rounding
// (GHOSTTY.md:61) is what makes the halves touch with no gap and no overlap; today each
// half rounds on its own.
function snapFractionalSplit(): Scene2D {
	const s = Scene2D.create(DARK);
	for (let i: int32 = 0; i < 6; i++) {
		const x: float32 = 16.0 + (i as float32) * 34.0;
		const fraction: float32 = 0.5 + (i as float32) * 0.07;
		s.add(s.rect(7.0 * fraction, 60.0, rgba(0.95, 0.40, 0.35, 1.0)).at(x, 20.0));
		s.add(s.rect(7.0 * (1.0 - fraction), 60.0, rgba(0.35, 0.85, 0.50, 1.0))
			.at(x + 7.0 * fraction, 20.0));
	}
	return s;
}

function snapFractionalOrigin(): Scene2D {
	const s = Scene2D.create(DARK);
	for (let i: int32 = 0; i < 8; i++) {
		const x: float32 = 14.0 + (i as float32) * 28.125;
		s.add(s.rect(20.0, 40.0, LIGHT).at(x, 20.0 + (i as float32) * 0.125));
	}
	return s;
}

function snapZeroBorder(): Scene2D {
	const s = Scene2D.create(DARK);
	for (let i: int32 = 0; i < 4; i++) {
		const box = s.rect(56.0, 52.0, rgba(0.30, 0.55, 0.85, 0.82))
			.at(18.0 + (i as float32) * 74.0, 34.0);
		box.setBoxStyle(BoxStyle.create(
			CornerRadii.uniform(4.0 + (i as float32) * 5.0),
			BorderWidths.uniform(0.0),
			rgba(1.0, 0.0, 0.8, 1.0),
		));
		s.add(box);
	}
	return s;
}

// ===== clip/ =====

function clipNestedMasks(): Scene2D {
	const s = Scene2D.create(DARK);
	const outer = s.mask(160.0, 110.0).at(30.0, 20.0);
	const inner = s.mask(90.0, 70.0).at(40.0, 25.0);
	inner.addChild(s.rect(200.0, 200.0, rgba(0.92, 0.52, 0.20, 1.0)).at(-30.0, -30.0));
	outer.addChild(s.rect(200.0, 40.0, rgba(0.30, 0.55, 0.85, 1.0)).at(-20.0, -10.0));
	outer.addChild(inner);
	s.add(outer);
	return s;
}

// The coarse scissor is this rotated Mask's AABB; the two projection intervals carried by
// the draw command provide its four exact fragment edges.
function clipRotatedMask(): Scene2D {
	const s = Scene2D.create(DARK);
	const m = s.mask(120.0, 80.0).at(128.0, 80.0);
	m.setRotation(0.5236);
	m.setPivot(60.0, 40.0);
	m.addChild(s.rect(260.0, 260.0, rgba(0.92, 0.52, 0.20, 1.0)).at(-130.0, -130.0));
	s.add(m);
	return s;
}

// Forty rows with only four overlapping the active clip. T1 asserts that off-clip rows emit
// no instances; this golden keeps the resulting picture pinned.
function clipScrolledList(): Scene2D {
	const s = Scene2D.create(DARK);
	const m = s.mask(200.0, 90.0).at(28.0, 30.0);
	for (let i: int32 = 0; i < 40; i++) {
		const stripe: Color = i % 2 == 0 ? rgba(0.22, 0.26, 0.34, 1.0) : rgba(0.16, 0.19, 0.25, 1.0);
		m.addChild(s.rect(190.0, 18.0, stripe).at(5.0, (i as float32) * 22.0 - 240.0));
	}
	s.add(m);
	return s;
}

function clipMaskScroll(): Scene2D {
	const s = Scene2D.create(DARK);
	const m = s.mask(200.0, 90.0).at(28.0, 30.0);
	for (let i: int32 = 0; i < 40; i++) {
		const stripe: Color = i % 2 == 0 ? rgba(0.22, 0.26, 0.34, 1.0) : rgba(0.16, 0.19, 0.25, 1.0);
		const row = s.rect(190.0, 18.0, stripe).at(5.0, (i as float32) * 22.0);
		row.addChild(s.label(String(i), 12.0, rgba(0.86, 0.90, 0.98, 1.0)).at(6.0, 2.0));
		m.addChild(row);
	}
	const inner = s.mask(60.0, 12.0).at(120.0, 12.0 * 22.0 + 3.0);
	inner.addChild(s.rect(90.0, 30.0, rgba(0.92, 0.52, 0.20, 1.0)).at(-10.0, -8.0));
	m.addChild(inner);
	m.setScrollBounds({ xMin: 0.0, yMin: 0.0, xMax: 200.0, yMax: 880.0 });
	m.scrollTo(4.0, 1000.0);
	m.scrollBy(-4.0, -549.0);
	s.add(m);
	return s;
}

function clipCameraPan(): Scene2D {
	const s = Scene2D.create(DARK);
	const left = s.mask(100.0, 60.0).at(-130.0, 10.0);
	left.addChild(s.rect(150.0, 24.0, rgba(0.30, 0.62, 0.92, 1.0)).at(-10.0, 6.0));
	left.addChild(s.label("left of zero", 12.0, rgba(0.95, 0.95, 0.98, 1.0)).at(4.0, 36.0));
	const outside = s.mask(40.0, 40.0).at(150.0, 0.0);
	outside.addChild(s.rect(120.0, 20.0, rgba(0.95, 0.20, 0.20, 1.0)).at(-90.0, 10.0));
	left.addChild(outside);
	s.add(left);
	const list = s.mask(90.0, 70.0).at(-20.0, 10.0);
	for (let i: int32 = 0; i < 12; i++) {
		const stripe: Color = i % 2 == 0 ? rgba(0.22, 0.26, 0.34, 1.0) : rgba(0.16, 0.19, 0.25, 1.0);
		const row = s.rect(86.0, 16.0, stripe).at(2.0, (i as float32) * 18.0);
		row.addChild(s.label(String(i), 11.0, rgba(0.86, 0.90, 0.98, 1.0)).at(4.0, 1.0));
		list.addChild(row);
	}
	list.scrollTo(0.0, 31.0);
	s.add(list);
	const card = s.rect(40.0, 30.0, rgba(0.95, 0.75, 0.30, 1.0)).at(20.0, 80.0);
	card.setFilter(glowFilter(rgba(1.0, 0.70, 0.25, 1.0), 6.0, 1.6));
	s.add(card);
	s.add(s.label("camera", 13.0, rgba(0.86, 0.90, 0.98, 1.0)).at(-134.0, 100.0));
	s.cam.x = -140.0;
	s.cam.y = -8.3;
	return s;
}

// Several views of one tree: the primary view draws the world layer at zoom 1, a minimap draws
// the same layer at zoom 0.4 clipped to the top-right corner, its label placed at that scale, and
// a HUD view draws the HUD layer at identity over both. The world's blue card hangs past the
// minimap's viewport, so the clip shows on its edge.
function viewsMinimapHud(): Scene2D {
	const s = Scene2D.create(DARK);
	const world = s.add(s.group());
	world.addChild(s.rect(236.0, 136.0, rgba(0.16, 0.19, 0.25, 1.0)).at(10.0, 12.0));
	for (let i: int32 = 0; i < 6; i++) {
		const fill: Color = i % 2 == 0 ? rgba(0.30, 0.62, 0.92, 1.0) : rgba(0.95, 0.75, 0.30, 1.0);
		const at: float32 = i as float32;
		const y: float32 = 28.0 + ((i % 3) as float32) * 26.0;
		world.addChild(s.rect(26.0, 26.0, fill).at(22.0 + at * 34.0, y));
	}
	world.addChild(s.rect(60.0, 18.0, rgba(0.35, 0.80, 0.45, 1.0)).at(200.0, 118.0));
	world.addChild(s.label("world map", 14.0, rgba(0.86, 0.90, 0.98, 1.0)).at(22.0, 116.0));
	const hud = s.add(s.group());
	hud.addChild(s.rect(84.0, 20.0, rgba(0.05, 0.06, 0.08, 0.85)).at(4.0, 136.0));
	hud.addChild(s.label("HUD 3 / 5", 12.0, rgba(0.95, 0.95, 0.98, 1.0)).at(10.0, 139.0));
	s.view.setLayers([world]);
	const mini = s.addView().setLayers([world]).setViewport(0.625, 0.0, 0.375, 0.375);
	mini.cam.zoom = 0.4;
	s.addView().setLayers([hud]);
	return s;
}

// CSS `overflow: hidden` with `border-radius` over every pipeline: a card's box and its rounded
// Mask share radii, so the children end on the box's antialiased edge; a square Mask crossing a
// rounded one, a rotated Mask with four different corners over a sprite, a rounded Mask inside a
// larger one over Graphics, and a scrolled list inside a rounded Mask.
function clipRoundedMask(): Scene2D {
	const s = Scene2D.create(DARK);
	const radii = CornerRadii.uniform(16.0);
	s.add(s.rect(100.0, 64.0, rgba(0.20, 0.24, 0.32, 1.0)).at(12.0, 12.0))
		.setBoxStyle(BoxStyle.create(radii, BorderWidths.uniform(0.0), rgba(0.0, 0.0, 0.0, 0.0)));
	const card = s.add(s.mask(100.0, 64.0).at(12.0, 12.0));
	card.setMaskRadii(radii);
	card.addChild(s.rect(70.0, 30.0, rgba(0.92, 0.52, 0.20, 1.0)).at(-10.0, -10.0));
	card.addChild(s.rect(60.0, 40.0, rgba(0.30, 0.55, 0.85, 1.0)).at(60.0, 40.0));
	const corner = card.addChild(s.mask(40.0, 30.0).at(70.0, -6.0));
	corner.addChild(s.rect(60.0, 60.0, rgba(0.35, 0.80, 0.45, 1.0)).at(-10.0, -10.0));

	const turned = s.add(s.mask(90.0, 60.0).at(190.0, 52.0));
	turned.setPivot(45.0, 30.0);
	turned.setRotation(0.5236);
	turned.setMaskRadii({ topLeft: 24.0, topRight: 0.0, bottomRight: 12.0, bottomLeft: 4.0 });
	turned.addChild(s.sprite(sheet().sub(0.0, 0.0, 64.0, 64.0)).at(-10.0, -10.0));
	turned.addChild(s.rect(60.0, 40.0, rgba(0.92, 0.80, 0.30, 1.0)).at(50.0, 30.0));

	const outer = s.add(s.mask(110.0, 60.0).at(12.0, 90.0));
	outer.setMaskRadii(CornerRadii.uniform(18.0));
	const g = outer.addChild(s.graphics());
	g.fillCheckerRect(0.0, 0.0, 110.0, 60.0,
		rgba(0.16, 0.17, 0.20, 1.0), rgba(0.82, 0.84, 0.88, 1.0), 8.0);
	const inner = outer.addChild(s.mask(50.0, 30.0).at(40.0, 15.0));
	inner.setMaskRadii(CornerRadii.uniform(8.0));
	inner.addChild(s.rect(80.0, 60.0, rgba(0.95, 0.30, 0.45, 1.0)).at(-15.0, -15.0));

	const frame = s.add(s.mask(100.0, 50.0).at(140.0, 106.0));
	frame.setMaskRadii(CornerRadii.uniform(12.0));
	const list = frame.addChild(s.mask(100.0, 50.0));
	for (let i: int32 = 0; i < 8; i++) {
		const stripe: Color = i % 2 == 0 ? rgba(0.22, 0.26, 0.34, 1.0) : rgba(0.30, 0.36, 0.48, 1.0);
		list.addChild(s.rect(100.0, 14.0, stripe).at(0.0, (i as float32) * 14.0));
	}
	list.scrollTo(0.0, 21.0);
	return s;
}

// ===== text/ =====

const CODE_LINE: string = "fn main() { let x: i32 = 42; }";

function textCode(): Scene2D {
	const s = Scene2D.create(DARK);
	s.add(s.label(CODE_LINE, 13.0, rgba(0.86, 0.90, 0.98, 1.0)).at(10.0, 14.0));
	s.add(s.label(CODE_LINE, 13.0, rgba(0.86, 0.90, 0.98, 1.0)).at(10.5, 36.0));
	s.add(s.label("0123456789 iiiimmmm WAVE", 13.0, rgba(0.95, 0.80, 0.45, 1.0)).at(10.0, 58.0));
	s.add(s.label(CODE_LINE, 26.0, rgba(0.86, 0.90, 0.98, 1.0)).at(10.0, 82.0));
	return s;
}

function textFilteredDpi125(): Scene2D {
	const s = Scene2D.create(DARK);
	const color: Color = rgba(0.86, 0.90, 0.98, 1.0);
	s.add(s.label(CODE_LINE, 13.0, color).at(FILTERED_TEXT_X, FILTERED_TEXT_Y));
	const host = s.group().at(FILTERED_TEXT_X, FILTERED_TEXT_Y + FILTERED_TEXT_SHIFT);
	host.setFilter(blurFilter(0.0));
	host.addChild(s.label(CODE_LINE, 13.0, color));
	s.add(host);
	return s;
}

function decoratedRun(len: int32, color: Color): TextRun {
	const clear: Color = rgba(0.0, 0.0, 0.0, 0.0);
	return {
		len: len, font: DEFAULT_FONT, color: color, background: clear, underline: clear,
		strikethrough: clear,
	};
}

function textDecorations(): Scene2D {
	const s = Scene2D.create(DARK);
	const white: Color = rgba(1.0, 1.0, 1.0, 1.0);
	const plain: Color = rgba(0.86, 0.90, 0.98, 1.0);
	const keyword: Color = rgba(0.78, 0.55, 0.95, 1.0);
	const code: TextRun[] = [
		decoratedRun(3, keyword),
		decoratedRun(1, plain),
		{ ...decoratedRun(5, rgba(0.98, 0.85, 0.45, 1.0)), background: rgba(0.30, 0.34, 0.46, 1.0) },
		decoratedRun(6, plain),
	];
	s.add(s.label("let total = 42;", 13.0, white).setTextRuns(code).at(10.3, 8.3));
	const wavy: TextRun[] = [
		decoratedRun(5, plain),
		{ ...decoratedRun(5, plain), underline: rgba(0.95, 0.35, 0.30, 1.0), underlineStyle: UnderlineStyle.Wavy },
		decoratedRun(5, plain),
	];
	s.add(s.label("wavy error here", 16.0, white).setTextRuns(wavy).at(10.0, 40.0));
	const lines: TextRun[] = [
		{ ...decoratedRun(6, plain), strikethrough: rgba(0.95, 0.60, 0.40, 1.0) },
		decoratedRun(5, plain),
		{ ...decoratedRun(10, plain), underline: rgba(0.45, 0.80, 0.95, 1.0) },
	];
	s.add(s.label("struck and underlined", 16.0, white).setTextRuns(lines).at(10.5, 76.4));
	return s;
}

function textUnderlineStyles(): Scene2D {
	const s = Scene2D.create(DARK);
	const white: Color = rgba(1.0, 1.0, 1.0, 1.0);
	const plain: Color = rgba(0.86, 0.90, 0.98, 1.0);
	const ink: Color = rgba(0.45, 0.80, 0.95, 1.0);
	const styles: UnderlineStyle[] = [UnderlineStyle.Double, UnderlineStyle.Dotted, UnderlineStyle.Dashed];
	const names: string[] = ["double underline", "dotted underline", "dashed underline"];
	for (let i = 0; i < 3; i++) {
		const runs: TextRun[] = [
			{ ...decoratedRun(names[i].length as int32, plain), underline: ink, underlineStyle: styles[i] },
		];
		s.add(s.label(names[i], 16.0, white).setTextRuns(runs).at(10.0, 8.0 + (i as float32) * 30.0));
	}
	const over: TextRun[] = [
		decoratedRun(4, plain),
		{ ...decoratedRun(8, plain), overline: rgba(0.95, 0.60, 0.40, 1.0) },
	];
	s.add(s.label("the overline", 16.0, white).setTextRuns(over).at(10.0, 104.0));
	return s;
}

function sizedRun(len: int32, size: float32, color: Color): TextRun {
	return { ...decoratedRun(len, color), size: size };
}

// Sizes on one baseline, a line of text around two boxes with a child drawn in each, and two
// highlights that cross where the text wraps.
function textRunSizes(): Scene2D {
	const s = Scene2D.create(DARK);
	const ink: Color = rgba(0.86, 0.90, 0.98, 1.0);
	const teal: Color = rgba(0.30, 0.75, 0.70, 1.0);
	s.add(s.label("small LARGE tiny", 16.0, ink).setTextRuns([
		sizedRun(6, 0.0, ink),
		{ ...sizedRun(5, 30.0, rgba(0.98, 0.85, 0.45, 1.0)), underline: rgba(0.95, 0.60, 0.40, 1.0) },
		sizedRun(5, 11.0, ink),
	]).at(10.3, 6.0));
	const boxed: NodeRef = s.label("press \u{FFFC} or \u{FFFC} to go", 16.0, ink).setTextRuns([
		sizedRun(6, 0.0, ink),
		{ ...sizedRun(1, 0.0, ink), box: { width: 34.0, ascent: 14.0, descent: 5.0 } },
		sizedRun(4, 0.0, ink),
		{ ...sizedRun(1, 0.0, ink), box: { width: 18.0, ascent: 22.0, descent: 2.0 } },
		sizedRun(6, 0.0, ink),
	]).at(10.0, 46.0);
	s.add(boxed);
	for (const run of [1, 3]) {
		const room: Bounds2D | null = boxed.textBox(run);
		if (room !== null) {
			boxed.addChild(s.rect(room.xMax - room.xMin, room.yMax - room.yMin, teal).at(room.xMin, room.yMin));
		}
	}
	const found: NodeRef = s.label("two people mark the same words here", 16.0, ink).setTextRuns([
		sizedRun(11, 0.0, ink), sizedRun(4, 22.0, ink), sizedRun(20, 0.0, ink),
	]).at(10.0, 80.0);
	found.setMaxWidth(190.0);
	found.setHighlights([
		{ start: 4, length: 20, color: rgba(0.20, 0.45, 0.85, 0.6) },
		{ start: 16, length: 14, color: rgba(0.85, 0.35, 0.45, 0.5) },
	]);
	s.add(found);
	return s;
}

function textCaretSelection(): Scene2D {
	const s = Scene2D.create(DARK);
	const code = s.label(CARET_TEXT, CARET_SIZE, rgba(0.86, 0.90, 0.98, 1.0)).at(CARET_X, CARET_Y);
	const selection: Color = rgba(
		CARET_SELECTION_R, CARET_SELECTION_G, CARET_SELECTION_B, CARET_SELECTION_A,
	);
	code.setSelectionRange(
		{ start: CARET_SELECTION_START, length: CARET_SELECTION_LENGTH },
		selection,
	);
	code.setCursorBlinkTime(0.0);
	code.setCursorIndex(CARET_SELECTION_START + CARET_SELECTION_LENGTH, rgba(1.0, 0.85, 0.3, 1.0));
	s.add(code);
	return s;
}

const CASCADIA_PATH: string = "tests/fonts/cascadiaSubset.ttf";
const CASCADIA_FAMILY: string = "Cascadia Subset";

function cascadiaFont(features: FontFeature[]): FontId {
	const fallbacks: string[] = [];
	const resolved = resolveFont({
		family: CASCADIA_FAMILY, weight: 400, style: FontStyle.Normal, features: features,
		fallbacks: fallbacks, sizeAdjust: SizeAdjust.None,
	});
	if (resolved.ok) { return resolved.value; }
	console.log(`golden: font "${CASCADIA_FAMILY}" was refused (${resolved.error.toString()})`);
	unreachable;
}

function textLigature(): Scene2D {
	registerFace(CASCADIA_PATH, CASCADIA_FAMILY, 400, FontStyle.Normal);
	const s = Scene2D.create(DARK);
	const on: FontFeature[] = [];
	const off: FontFeature[] = [{ tag: "calt", value: 0 }];
	const warm: Color = rgba(0.95, 0.80, 0.45, 1.0);
	const cool: Color = rgba(0.45, 0.80, 0.95, 1.0);
	s.add(
		s.label(LIGATURE_TEXT, LIGATURE_SIZE, warm).setFont(cascadiaFont(on))
			.at(LIGATURE_X, LIGATURE_Y),
	);
	s.add(
		s.label(LIGATURE_TEXT, LIGATURE_SIZE, warm).setFont(cascadiaFont(off))
			.at(LIGATURE_X, LIGATURE_Y + LIGATURE_STEP),
	);
	const font: FontId = cascadiaFont(on);
	const clear: Color = rgba(0.0, 0.0, 0.0, 0.0);
	const split: TextRun[] = [];
	for (let i: int32 = 0; i < LIGATURE_TEXT.length; i++) {
		split.push({
			len: 1, font: font, color: i % 2 == 0 ? warm : cool, background: clear,
			underline: clear, strikethrough: clear,
		});
	}
	s.add(
		s.label(LIGATURE_TEXT, LIGATURE_SIZE, warm).setFont(font).setTextRuns(split)
			.at(LIGATURE_X, LIGATURE_Y + LIGATURE_STEP * 2.0),
	);
	return s;
}

const EMOJI_PATH: string = "tests/fonts/NotoColorEmoji-subset.ttf";
const EMOJI_COLR_PATH: string = "tests/fonts/colrSynthetic.ttf";
const EMOJI_SBIX_PATH: string = "tests/fonts/sbixSynthetic.ttf";
const EMOJI_TEXT_PATH: string = "tests/fonts/textSymbol.ttf";
const EMOJI_LATIN_PATH: string = "assets/font.ttf";

function emojiFont(first: string, second: string): FontId {
	const font = addFont(EMOJI_LATIN_PATH);
	if (!font.ok) {
		console.log(`golden: font "${EMOJI_LATIN_PATH}" was refused (${font.error.toString()})`);
		unreachable;
	}
	addFallbackFont(font.value, first);
	if (!second.equals("")) { addFallbackFont(font.value, second); }
	return font.value;
}

function emojiRow(index: int32): float32 {
	return COLOUR_EMOJI_Y + COLOUR_EMOJI_STEP * (index as float32);
}

function textColourEmoji(): Scene2D {
	const s = Scene2D.create(DARK);
	const ink: Color = rgba(0.86, 0.90, 0.98, 1.0);
	const noto: FontId = emojiFont(EMOJI_PATH, "");
	const sizes: float32[] = [13.0, 16.0, 24.0];
	const strip: string = "\u{1F600}\u{1F44D}\u{1F680}\u{1F389}";
	let x: float32 = COLOUR_EMOJI_X;
	for (const size of sizes) {
		s.add(s.label(strip, size, ink).setFont(noto).at(x, emojiRow(0)));
		x = x + size * 5.2;
	}
	const colr: FontId = emojiFont(EMOJI_COLR_PATH, "");
	s.add(s.label("a\u{1F600}b", 16.0, ink).setFont(colr).at(10.0, emojiRow(1)));
	const sbix: FontId = emojiFont(EMOJI_SBIX_PATH, "");
	s.add(s.label("a\u{1F600}b", 16.0, ink).setFont(sbix).at(80.0, emojiRow(1)));
	const pair: FontId = emojiFont(EMOJI_PATH, EMOJI_TEXT_PATH);
	const hearts = s.label("\u{2764}\u{FE0E} \u{2764}\u{FE0F}", 16.0, ink).setFont(pair);
	s.add(hearts.at(10.0, emojiRow(2)));
	const faded = s.label("a\u{1F600}b\u{1F680}", 16.0, ink).setFont(noto).at(10.0, emojiRow(3));
	s.add(faded.setAlpha(0.5));
	const mixed = s.label("Hi \u{1F600} there \u{1F680} ok", 16.0, ink).setFont(noto);
	s.add(mixed.at(10.0, emojiRow(4)));
	return s;
}

// ===== text/spriteGlyphs =====

const SPRITE_SIZE: float32 = 14.0;
const SPRITE_MARGIN: float32 = 8.0;

struct SpriteGrid {
	forceWidth: float32;
	pitch: float32;
	spacing: float32;
}

// A terminal host's grid for DPI `dpi`: the cell is whole device pixels (spriteCellFor), a
// column is forceWidth local units wide, and a row pitch is the cell height, so the line spacing
// makes up the difference between the font's line height and it.
function spriteGrid(dpi: float32): SpriteGrid {
	when (voidSprites) {
		const cell = spriteCellFor(DEFAULT_FONT, SPRITE_SIZE * dpi);
		const m = faceMetrics(fontFace(DEFAULT_FONT), SPRITE_SIZE);
		const pitch: float32 = (cell.height as float32) / dpi;
		return {
			forceWidth: (cell.width as float32) / dpi,
			pitch: pitch,
			spacing: pitch - (m.ascent + m.descent + m.lineGap),
		};
	} else {
		console.log("text/spriteGlyphs: the scene needs a build with -d:voidSprites");
		unreachable;
	}
}

function spriteBlock(
	s: Scene2D, g: SpriteGrid, text: string, column: int32, row: int32, ink: Color,
): NodeRef {
	const block = s.label(text, SPRITE_SIZE, ink).at(
		SPRITE_MARGIN + (column as float32) * g.forceWidth,
		SPRITE_MARGIN + (row as float32) * g.pitch,
	);
	block.setForceWidth(g.forceWidth);
	block.setLineSpacing(g.spacing);
	s.add(block);
	return block;
}

function spriteRun(length: int32, ink: Color, behind: Color): TextRun {
	const clear: Color = rgba(0.0, 0.0, 0.0, 0.0);
	return {
		len: length, font: DEFAULT_FONT, color: ink, background: behind, underline: clear,
		strikethrough: clear,
	};
}

function spriteGlyphsAt(dpi: float32): Scene2D {
	const s = Scene2D.create(DARK);
	const g = spriteGrid(dpi);
	const ink: Color = rgba(0.86, 0.90, 0.98, 1.0);
	const clear: Color = rgba(0.0, 0.0, 0.0, 0.0);
	const heavy: string = "\u{250F}\u{2501}\u{2501}\u{2533}\u{2501}\u{2501}\u{2513}\n" +
		"\u{2503}ab\u{2503}cd\u{2503}\n\u{2517}\u{2501}\u{2501}\u{253B}\u{2501}\u{2501}\u{251B}";
	const round: string = "\u{256D}\u{2500}\u{2500}\u{252C}\u{2500}\u{2500}\u{256E}\n" +
		"\u{2502}ab\u{2502}cd\u{2502}\n\u{2570}\u{2500}\u{2500}\u{2534}\u{2500}\u{2500}\u{256F}";
	const double: string = "\u{2554}\u{2550}\u{2550}\u{2566}\u{2550}\u{2550}\u{2557}\n" +
		"\u{2551}ab\u{2551}cd\u{2551}\n\u{255A}\u{2550}\u{2550}\u{2569}\u{2550}\u{2550}\u{255D}";
	spriteBlock(s, g, heavy, 0, 0, ink);
	spriteBlock(s, g, round, 9, 0, ink);
	spriteBlock(s, g, double, 18, 0, ink);
	const dashes: string = "\u{2504}\u{2505}\u{2506}\u{2507}\u{2508}\u{2509}\u{250A}\u{250B}" +
		"\u{254C}\u{254D}\u{254E}\u{254F}";
	spriteBlock(s, g, dashes, 0, 3, ink);
	const shades: string = "\u{2591}\u{2592}\u{2593}\u{2588}\u{2593}\u{2592}\u{2591} " +
		"\u{2581}\u{2582}\u{2583}\u{2584}\u{2585}\u{2586}\u{2587}\u{2588} " +
		"\u{258F}\u{258E}\u{258D}\u{258C}\u{258B}\u{258A}\u{2589}\u{2588}";
	spriteBlock(s, g, shades, 0, 4, ink);
	const quadrants: string = "\u{2596}\u{2597}\u{2598}\u{2599}\u{259A}\u{259B}\u{259C}\u{259D}" +
		"\u{259E}\u{259F} \u{1FB00}\u{1FB01}\u{1FB02}\u{1FB03}\u{1FB04}\u{1FB05}\u{1FB06}" +
		"\u{1FB07} \u{1CD00}\u{1CD01}\u{1CD02}\u{1CD03}\u{1CD04}\u{1CD05}";
	spriteBlock(s, g, quadrants, 0, 5, ink);
	const braille: string = "\u{2800}\u{2801}\u{2803}\u{2807}\u{2847}\u{28C7}\u{28E7}\u{28F7}" +
		"\u{28FF} \u{2840}\u{2880}\u{28C0}\u{2824}\u{2812}\u{2849}";
	spriteBlock(s, g, braille, 0, 6, ink);
	const diagonals: string = "\u{2571}\u{2572}\u{2573} \u{25E2}\u{25E3}\u{25E4}\u{25E5} " +
		"\u{25F8}\u{25F9}\u{25FA}\u{25FF} \u{E0B8}\u{E0BA}\u{E0BC}\u{E0BE} " +
		"\u{E0B9}\u{E0BB}";
	spriteBlock(s, g, diagonals, 0, 7, ink);
	const blue: Color = rgba(0.20, 0.38, 0.78, 1.0);
	const green: Color = rgba(0.22, 0.62, 0.38, 1.0);
	const amber: Color = rgba(0.88, 0.62, 0.18, 1.0);
	const white: Color = rgba(0.96, 0.97, 1.0, 1.0);
	const prompt: string = " ~ \u{E0B0} void \u{E0B0} main \u{E0B0}";
	const promptRuns: TextRun[] = [
		spriteRun(3, white, blue),
		spriteRun(1, blue, green),
		spriteRun(6, white, green),
		spriteRun(1, green, amber),
		spriteRun(6, DARK, amber),
		spriteRun(1, amber, clear),
	];
	spriteBlock(s, g, prompt, 0, 8, ink).setTextRuns(promptRuns);
	const shapes: string = "\u{E0B6}\u{E0B4} \u{E0B2}\u{E0B3}\u{E0B1}\u{E0B0} \u{E0D2}\u{E0D4}";
	const shapeRuns: TextRun[] = [
		spriteRun(2, green, clear),
		spriteRun(1, ink, clear),
		spriteRun(4, blue, clear),
		spriteRun(1, ink, clear),
		spriteRun(2, amber, clear),
	];
	spriteBlock(s, g, shapes, 0, 9, ink).setTextRuns(shapeRuns);
	const tinted: string = "ab\u{2588}\u{2593}\u{2592}\u{2591}cd\u{2800}\u{28FF}" +
		"\u{2571}\u{2572}\u{2573}";
	const tintedRuns: TextRun[] = [
		spriteRun(2, ink, clear),
		spriteRun(2, amber, clear),
		spriteRun(2, green, clear),
		spriteRun(2, ink, clear),
		spriteRun(2, blue, clear),
		spriteRun(3, white, clear),
	];
	spriteBlock(s, g, tinted, 0, 10, ink).setTextRuns(tintedRuns);
	return s;
}

function textSpriteGlyphsDpi100(): Scene2D { return spriteGlyphsAt(1.0); }
function textSpriteGlyphs(): Scene2D { return spriteGlyphsAt(1.25); }
function textSpriteGlyphsDpi150(): Scene2D { return spriteGlyphsAt(1.5); }

const HEBREW_PATH: string = "tests/fonts/notoSansHebrewSubset.ttf";
const ARABIC_PATH: string = "tests/fonts/notoSansArabicSubset.ttf";
const SHALOM: string = "\u{5E9}\u{5DC}\u{5D5}\u{5DD}";
const HEBREW_PHRASE: string =
	"\u{5E9}\u{5DC}\u{5D5}\u{5DD} \u{5E2}\u{5D5}\u{5DC}\u{5DD} " +
	"\u{5D1}\u{5E8}\u{5D0}\u{5E9}\u{5D9}\u{5EA}";
const MARHABA: string = "\u{645}\u{631}\u{62D}\u{628}\u{627}";
const SALAAM: string = "\u{627}\u{644}\u{633}\u{644}\u{627}\u{645} " +
	"\u{639}\u{644}\u{64A}\u{643}\u{645}";
const KITAB_MUHAMMAD: string = "\u{643}\u{62A}\u{627}\u{628} \u{645}\u{62D}\u{645}\u{62F}";
const BIDI_INK: Color = { r: 0.86, g: 0.90, b: 0.98, a: 1.0 };
const BIDI_ROW: float32 = 32.0;

function bidiFont(path: string): FontId {
	const added = addFont(path);
	if (added.ok) { return added.value; }
	console.log(`golden: ${path} did not load`);
	unreachable;
}

function bidiRun(len: int32, font: FontId, background: Color): TextRun {
	const clear: Color = rgba(0.0, 0.0, 0.0, 0.0);
	return {
		len: len, font: font, color: BIDI_INK, background: background, underline: clear,
		strikethrough: clear,
	};
}

function textBidiHebrew(): Scene2D {
	const s = Scene2D.create(DARK);
	const font = bidiFont(HEBREW_PATH);
	s.add(s.label(HEBREW_PHRASE, 18.0, BIDI_INK).setFont(font).at(12.0, 8.0));
	s.add(
		s.label(HEBREW_PHRASE, 18.0, BIDI_INK).setFont(font).setMaxWidth(296.0)
			.setTextAlign(Align.Right).at(12.0, 8.0 + BIDI_ROW),
	);
	s.add(
		s.label("abc 123", 18.0, BIDI_INK).setFont(font).setTextDirection(TextDirection.Rtl)
			.setMaxWidth(296.0).setTextAlign(Align.Right).at(12.0, 8.0 + BIDI_ROW * 2.0),
	);
	return s;
}

function textBidiHebrewWrap(): Scene2D {
	const s = Scene2D.create(DARK);
	const font = bidiFont(HEBREW_PATH);
	s.add(
		s.label(HEBREW_PHRASE + " " + HEBREW_PHRASE, 18.0, BIDI_INK).setFont(font)
			.setMaxWidth(150.0).setLineSpacing(2.0).at(12.0, 8.0),
	);
	s.add(
		s.label(HEBREW_PHRASE + " " + HEBREW_PHRASE, 18.0, BIDI_INK).setFont(font)
			.setMaxWidth(120.0).setTruncate(Truncate.End).at(182.0, 8.0),
	);
	return s;
}

function textBidiMixedLatinHebrew(): Scene2D {
	const s = Scene2D.create(DARK);
	const font = bidiFont(HEBREW_PATH);
	const mixed: string = "abc (" + SHALOM + ") 123 def";
	s.add(s.label(mixed, 18.0, BIDI_INK).setFont(font).at(12.0, 8.0));
	s.add(
		s.label(mixed, 18.0, BIDI_INK).setFont(font).setTextDirection(TextDirection.Rtl)
			.setMaxWidth(296.0).setTextAlign(Align.Right).at(12.0, 8.0 + BIDI_ROW),
	);
	s.add(
		s.label(SHALOM + " abc " + SHALOM, 18.0, BIDI_INK).setFont(font)
			.at(12.0, 8.0 + BIDI_ROW * 2.0),
	);
	return s;
}

function textBidiArabic(): Scene2D {
	const s = Scene2D.create(DARK);
	const font = bidiFont(ARABIC_PATH);
	s.add(s.label(MARHABA, 24.0, BIDI_INK).setFont(font).at(12.0, 6.0));
	s.add(
		s.label(SALAAM, 24.0, BIDI_INK).setFont(font).setMaxWidth(296.0)
			.setTextAlign(Align.Right).at(12.0, 6.0 + 36.0),
	);
	s.add(s.label(KITAB_MUHAMMAD, 24.0, BIDI_INK).setFont(font).at(12.0, 6.0 + 72.0));
	return s;
}

function textBidiArabicMixed(): Scene2D {
	const s = Scene2D.create(DARK);
	const font = bidiFont(ARABIC_PATH);
	s.add(s.label(SALAAM, 22.0, BIDI_INK).setFont(font).at(12.0, 6.0));
	s.add(s.label(SALAAM, 22.0, BIDI_INK).setFont(font).setLetterSpacing(3.0).at(12.0, 42.0));
	const first: Color = rgba(0.30, 0.34, 0.46, 1.0);
	const second: Color = rgba(0.38, 0.30, 0.20, 1.0);
	const runs: TextRun[] = [
		bidiRun(6, font, first),
		bidiRun(1, font, rgba(0.0, 0.0, 0.0, 0.0)),
		bidiRun(5, font, second),
	];
	s.add(s.label(SALAAM, 22.0, BIDI_INK).setFont(font).setTextRuns(runs).at(12.0, 78.0));
	return s;
}

function textBidiSelection(): Scene2D {
	const s = Scene2D.create(DARK);
	const font = bidiFont(HEBREW_PATH);
	const selection: Color = rgba(0.30, 0.50, 0.90, 0.5);
	const mixed = s.label("abc " + SHALOM + " def", 18.0, BIDI_INK).setFont(font).at(12.0, 8.0);
	mixed.setSelectionRange({ start: 6, length: 5 }, selection);
	mixed.setCursorBlinkTime(0.0);
	mixed.setCursorIndex(6, rgba(1.0, 0.85, 0.3, 1.0));
	s.add(mixed);
	const hebrew = s.label(HEBREW_PHRASE, 18.0, BIDI_INK).setFont(font).setMaxWidth(296.0)
		.setTextAlign(Align.Right).at(12.0, 8.0 + 44.0);
	hebrew.setSelectionRange({ start: 2, length: 8 }, selection);
	hebrew.setCursorBlinkTime(0.0);
	hebrew.setCursorIndex(2, rgba(1.0, 0.85, 0.3, 1.0));
	s.add(hebrew);
	return s;
}

function textBidiDecorations(): Scene2D {
	const s = Scene2D.create(DARK);
	const font = bidiFont(HEBREW_PATH);
	const clear: Color = rgba(0.0, 0.0, 0.0, 0.0);
	const runs: TextRun[] = [
		bidiRun(4, font, rgba(0.30, 0.34, 0.46, 1.0)),
		{ ...bidiRun(1, font, clear), underline: rgba(0.95, 0.35, 0.30, 1.0), underlineStyle: UnderlineStyle.Wavy },
		bidiRun(4, font, rgba(0.38, 0.30, 0.20, 1.0)),
		{ ...bidiRun(3, font, clear), strikethrough: rgba(0.95, 0.60, 0.40, 1.0) },
		bidiRun(2, font, clear),
	];
	s.add(
		s.label("ab \u{5E9}\u{5DC}\u{5D5} cde fgh", 20.0, BIDI_INK).setFont(font)
			.setTextRuns(runs).at(12.0, 10.0),
	);
	return s;
}

function textWrapped(): Scene2D {
	const s = Scene2D.create(DARK);
	const paragraph = s.label(
		"The quick brown fox jumps over the lazy void dog and keeps running.",
		16.0,
		rgba(0.82, 0.88, 1.0, 1.0),
	).at(12.0, 12.0);
	paragraph.setMaxWidth(210.0);
	paragraph.setLineSpacing(3.0);
	paragraph.setLetterSpacing(1.0);
	s.add(paragraph);
	return s;
}

function textCjkFallback(): Scene2D {
	addFallbackFont(DEFAULT_FONT, "tests/fonts/NotoSansSC-subset.ttf");
	const s = Scene2D.create(DARK);
	s.add(s.label("void2d 渲染测试 — 你好世界", 16.0, rgba(0.86, 0.90, 0.98, 1.0)).at(10.0, 12.0));
	s.add(s.label("汉字 fallback: 字体 A你V", 13.0, rgba(0.95, 0.80, 0.45, 1.0)).at(10.5, 44.0));
	s.add(s.label("中文 and Latin, one run", 13.0, rgba(0.82, 0.88, 1.0, 1.0)).at(10.0, 70.0));
	return s;
}

function fontOf(weight: int32, style: FontStyle, adjust: SizeAdjust): Font {
	const features: FontFeature[] = [];
	const fallbacks: string[] = ["Noto Sans SC"];
	return {
		family: "Inter", weight: weight, style: style, features: features, fallbacks: fallbacks,
		sizeAdjust: adjust,
	};
}

function fontIdOf(font: Font): FontId {
	const resolved = resolveFont(font);
	if (resolved.ok) { return resolved.value; }
	console.log(`golden: font "${font.family}" was refused (${resolved.error.toString()})`);
	unreachable;
}

function styledLabel(s: Scene2D, text: string, font: Font, y: float32): void {
	s.add(s.label(text, 16.0, rgba(0.86, 0.90, 0.98, 1.0)).setFont(fontIdOf(font)).at(10.0, y));
}

function textFontStyles(): Scene2D {
	registerFace("tests/fonts/NotoSansSC-subset.ttf", "Noto Sans SC", 400, FontStyle.Normal);
	const s = Scene2D.create(DARK);
	styledLabel(s, "Regular 400 你好 void2d", fontOf(400, FontStyle.Normal, SizeAdjust.None), 4.0);
	styledLabel(s, "Bold 700 你好 void2d", fontOf(700, FontStyle.Normal, SizeAdjust.None), 26.0);
	styledLabel(s, "Italic 你好 void2d", fontOf(400, FontStyle.Italic, SizeAdjust.None), 48.0);
	styledLabel(s, "Bold italic 你好 void2d", fontOf(700, FontStyle.Italic, SizeAdjust.None), 70.0);
	styledLabel(s, "ic-width 你好 void2d", fontOf(400, FontStyle.Normal, SizeAdjust.IcWidth), 94.0);
	return s;
}

function textMultilineAlign(): Scene2D {
	const s = Scene2D.create(DARK);
	const left = s.label("void2d\nleft\naligned", 20.0, rgba(0.92, 0.96, 1.0, 1.0)).at(14.0, 12.0);
	const centred = s.label("void2d\ncentred\naligned", 20.0, rgba(0.92, 0.96, 1.0, 1.0))
		.at(160.0, 12.0);
	centred.setTextAlign(Align.Center);
	const right = s.label("void2d\nright\naligned", 20.0, rgba(0.92, 0.96, 1.0, 1.0))
		.at(306.0, 12.0);
	right.setTextAlign(Align.Right);
	s.add(left);
	s.add(centred);
	s.add(right);
	return s;
}

// ===== image/ =====

// ===== image/animatedFrames =====

const ANIM_FRAME_W: int32 = 16;
const ANIM_FRAME_H: int32 = 12;
const ANIM_DELAYS: int32[] = [10, 30, 20, 20];

function animFramePattern(frame: int32): Vec<uint8> {
	let indices: Vec<uint8> = [];
	for (let y: int32 = 0; y < ANIM_FRAME_H; y++) {
		for (let x: int32 = 0; x < ANIM_FRAME_W; x++) {
			let index: int32 = 0;
			if (frame == 0) { index = y % 2; }
			if (frame == 1) { index = 2 + (x % 2); }
			if (frame == 2) { index = ((x / 2) + (y / 2)) % 2 == 0 ? 0 : 2; }
			if (frame == 3) { index = ((x + y) / 4) % 4; }
			indices.push(index as uint8);
		}
	}
	return indices;
}

function animGif(): Vec<uint8> {
	let frames: Vec<GifFrame> = [];
	for (let f: int32 = 0; f < 4; f++) {
		frames.push({
			x: 0, y: 0, w: ANIM_FRAME_W, h: ANIM_FRAME_H, indices: animFramePattern(f),
			delayCentiseconds: ANIM_DELAYS[f], disposal: 1,
		});
	}
	return animatedGif(0x39, ANIM_FRAME_W, ANIM_FRAME_H, frames);
}

function animSheet(): AnimationSheet {
	const decoded = decodeAnimation(animGif());
	if (!decoded.ok) {
		console.log(`golden: the animated frames GIF did not decode (${decoded.error.toString()})`);
		unreachable;
	}
	const sheet = uploadAnimation(decoded.value);
	if (!sheet.ok) {
		console.log(`golden: the animated frames sheet was refused (${sheet.error.toString()})`);
		unreachable;
	}
	return sheet.value;
}

function imageAnimatedFrames(): Scene2D {
	const s = Scene2D.create(DARK);
	const sheet: AnimationSheet = animSheet();
	const scale: float32 = 2.0;
	const stepX: float32 = 44.0;
	for (let f: int32 = 0; f < 4; f++) {
		const pinned = s.animation(sheet).at(8.0 + stepX * (f as float32), 10.0);
		pinned.setScale(scale).setFrame(f).setPaused(true);
		s.add(pinned);
	}
	const ticked = s.animation(sheet).at(8.0 + stepX * 4.0, 10.0).setScale(scale);
	const paused = s.animation(sheet).at(8.0, 56.0).setScale(scale);
	const styled = s.animation(sheet).at(8.0 + stepX, 56.0).setScale(scale).setFrame(3);
	styled.setPaused(true);
	styled.setImageStyle(imageStyle(
		{ topLeft: 2.0, topRight: 8.0, bottomRight: 2.0, bottomLeft: 8.0 }, false, ObjectFit.Fill,
	));
	const crisp = s.animation(sheet).at(8.0 + stepX * 2.0, 56.0).setScale(scale);
	crisp.setFrame(2).setPaused(true);
	crisp.setSmooth(Smooth.Off);
	s.add(ticked);
	s.add(paused);
	s.add(styled);
	s.add(crisp);
	s.tick(0.1);
	paused.setPaused(true);
	s.tick(0.3);
	return s;
}

function imageNearestLinear(): Scene2D {
	const s = Scene2D.create(DARK);
	const t = sheet();
	const pixels = t.sub(t.texW * 0.40, t.texH * 0.38, 14.0, 14.0);
	const nearest = s.sprite(pixels).at(16.0, 20.0);
	nearest.setSize(96.0, 96.0);
	nearest.setSmooth(Smooth.Off);
	const linear = s.sprite(pixels).at(128.0, 20.0);
	linear.setSize(96.0, 96.0);
	s.add(nearest);
	s.add(linear);
	return s;
}

// tileWrap. `sub` divides by texW/texH, so a sub-rect three times the sheet has u1 = v1 = 3:
// under CLAMP_TO_EDGE the last row and column stretch across the whole sprite, under REPEAT
// the sheet tiles 3x3. The two halves of this scene differ in nothing but `tileWrap`, so a
// golden that shows them identical means the flag reached no sampler.
function imageTileWrap(): Scene2D {
	const s = Scene2D.create(DARK);
	const t = sheet();
	const thrice = t.sub(0.0, 0.0, t.texW * 3.0, t.texH * 3.0);
	const clamped = s.sprite(thrice).at(16.0, 16.0);
	clamped.setSize(104.0, 104.0);
	const wrapped = s.sprite(thrice).at(136.0, 16.0);
	wrapped.setSize(104.0, 104.0);
	wrapped.setTileWrap(true);
	s.add(clamped);
	s.add(wrapped);
	return s;
}

// The `smooth` tri-state resolved against a scene whose default is nearest. The left sprite
// says nothing and must follow the scene; the right one says `Smooth.On` and must win over
// it. If `Smooth.Inherit` were treated as "on", the two halves would be identical.
function imageSceneSmooth(): Scene2D {
	const s = Scene2D.create(DARK);
	s.defaultSmooth = false;
	const t = sheet();
	const pixels = t.sub(t.texW * 0.40, t.texH * 0.38, 14.0, 14.0);
	const inherits = s.sprite(pixels).at(16.0, 20.0);
	inherits.setSize(96.0, 96.0);
	const overrides = s.sprite(pixels).at(128.0, 20.0);
	overrides.setSize(96.0, 96.0);
	overrides.setSmooth(Smooth.On);
	s.add(inherits);
	s.add(overrides);
	return s;
}

function imageSubFlip(): Scene2D {
	const s = Scene2D.create(DARK);
	const t = sheet();
	const half = t.sub(0.0, 0.0, t.texW * 0.5, t.texH * 0.5);
	const plain = s.sprite(half).at(10.0, 16.0);
	plain.setSize(68.0, 68.0);
	const mirroredX = s.sprite(half.flipX()).at(156.0, 16.0);
	mirroredX.setSize(68.0, 68.0);
	const mirroredY = s.sprite(half.flipY()).at(166.0, 84.0);
	mirroredY.setSize(68.0, 68.0);
	const whole = s.sprite(t).at(88.0, 92.0);
	whole.setSize(68.0, 68.0);
	s.add(plain);
	s.add(mirroredX);
	s.add(mirroredY);
	s.add(whole);
	return s;
}

function imageColorPipeline(): Scene2D {
	const s = Scene2D.create(DARK);
	const t = sheet();
	const greyed = s.sprite(t).at(10.0, 16.0);
	greyed.setSize(64.0, 64.0);
	greyed.setColorMatrix(colorMatrixGrayscale(1.0));
	const added = s.sprite(t).at(84.0, 16.0);
	added.setSize(64.0, 64.0);
	added.setColorAdd(rgba(0.35, 0.0, 0.0, 0.0));
	const keyBackground = s.rect(64.0, 64.0, rgba(0.20, 0.85, 0.85, 1.0)).at(158.0, 16.0);
	const keyed = s.sprite(t).at(158.0, 16.0);
	keyed.setSize(64.0, 64.0);
	keyed.setColorKey(rgba(0.05, 0.05, 0.07, 1.0));
	const additive = s.sprite(t).at(84.0, 90.0);
	additive.setSize(64.0, 64.0);
	additive.setBlend(BlendMode.Add);
	additive.setAlpha(0.6);
	s.add(greyed);
	s.add(added);
	s.add(keyBackground);
	s.add(keyed);
	s.add(s.rect(64.0, 64.0, rgba(0.35, 0.25, 0.15, 1.0)).at(84.0, 90.0));
	s.add(additive);
	return s;
}
function styledImage(
	s: Scene2D,
	t: Tile,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
	fit: ObjectFit,
	radii: CornerRadii,
	grayscale: boolean,
): NodeRef {
	const image = s.sprite(t).at(x, y);
	image.setSize(w, h);
	image.setImageStyle(imageStyle(radii, grayscale, fit));
	return image;
}

function imageObjectFit(): Scene2D {
	const s = Scene2D.create(DARK);
	const t = sheet();
	const wide = t.sub(0.0, 0.0, t.texW, t.texH * 0.5);
	const small = t.sub(t.texW * 0.35, t.texH * 0.35, 48.0, 24.0);
	const square: CornerRadii = CornerRadii.uniform(0.0);
	const xs: float32[] = [10.0, 110.0, 210.0, 60.0, 170.0];
	const ys: float32[] = [14.0, 14.0, 14.0, 116.0, 116.0];
	for (let i: int32 = 0; i < 5; i++) {
		s.add(s.rect(90.0, 78.0, rgba(0.20, 0.22, 0.28, 1.0)).at(xs[i], ys[i]));
	}
	s.add(styledImage(s, wide, xs[0], ys[0], 90.0, 78.0, ObjectFit.Fill, square, false));
	s.add(styledImage(s, wide, xs[1], ys[1], 90.0, 78.0, ObjectFit.Contain, square, false));
	s.add(styledImage(s, wide, xs[2], ys[2], 90.0, 78.0, ObjectFit.Cover, square, false));
	s.add(styledImage(s, small, xs[3], ys[3], 90.0, 78.0, ObjectFit.ScaleDown, square, false));
	s.add(styledImage(s, wide, xs[4], ys[4], 90.0, 78.0, ObjectFit.None, square, false));
	return s;
}

function imageCornerRadii(): Scene2D {
	const s = Scene2D.create(DARK);
	const image = styledImage(s, sheet(), 86.0, 48.0, 148.0, 112.0, ObjectFit.Cover,
		{ topLeft: 5.0, topRight: 18.0, bottomRight: 38.0, bottomLeft: 12.0 }, false);
	image.setPivot(74.0, 56.0);
	image.setRotation(0.31);
	image.setAlpha(0.82);
	s.add(image);
	return s;
}

function imageGrayscale(): Scene2D {
	const s = Scene2D.create(DARK);
	const radii: CornerRadii = CornerRadii.uniform(12.0);
	s.add(styledImage(s, sheet(), 18.0, 28.0, 132.0, 132.0,
		ObjectFit.Cover, radii, false));
	s.add(styledImage(s, sheet(), 170.0, 28.0, 132.0, 132.0,
		ObjectFit.Cover, radii, true));
	return s;
}

function packTexel(r: int32, g: int32, b: int32, a: int32): uint32 {
	const packed: uint64 = (a as uint64) * 16777216 + (b as uint64) * 65536
		+ (g as uint64) * 256 + (r as uint64);
	return packed as uint32;
}

function byAlpha(c: int32, a: int32): int32 {
	return (c * a + 127) / 255;
}

function alphaRampTile(banded: boolean, premultiply: boolean): Tile {
	const n: int32 = PREMULTIPLIED_SIZE;
	const bandR: int32[] = [230, 40, 60, 240];
	const bandG: int32[] = [60, 200, 90, 220];
	const bandB: int32[] = [40, 90, 220, 60];
	let texels: Vec<uint32> = new Array(n * n);
	for (let y: int32 = 0; y < n; y++) {
		const band: int32 = (y * 4) / n;
		const r: int32 = banded ? bandR[band] : 230;
		const g: int32 = banded ? bandG[band] : 40 + (y * 160) / (n - 1);
		const b: int32 = banded ? bandB[band] : 200 - (y * 150) / (n - 1);
		for (let x: int32 = 0; x < n; x++) {
			const a: int32 = banded ? 128 + (x * 127) / (n - 1) : (x * 255) / (n - 1);
			texels[y * n + x] = premultiply
				? packTexel(byAlpha(r, a), byAlpha(g, a), byAlpha(b, a), a)
				: packTexel(r, g, b, a);
		}
	}
	const made: Result<Texture, TextureError> = Texture.fromPixels(texels, n, n, true);
	if (!made.ok) {
		console.log(`FAIL golden: a ${n}x${n} texture was refused, ${made.error.toString()}`);
		unreachable;
	}
	const t = tile(made.value, n as float32, n as float32);
	return premultiply ? t.premultiplied() : t;
}

function imagePremultipliedEffect(): Scene2D {
	const s = Scene2D.create(DARK);
	for (let k: int32 = 0; k < 2; k++) {
		const x: float32 = PREMULTIPLIED_X + (k as float32) * PREMULTIPLIED_SHIFT;
		const tinted = s.sprite(alphaRampTile(false, k == 1)).at(x, PREMULTIPLIED_Y);
		tinted.setColorMatrix(colorMatrixGrayscale(1.0));
		tinted.setColorAdd(rgba(0.15, 0.05, 0.0, 0.0));
		s.add(tinted);
		const keyed = s.sprite(alphaRampTile(true, k == 1))
			.at(x, PREMULTIPLIED_Y + PREMULTIPLIED_ROW_STEP);
		keyed.setColorKey(rgba((40.0 / 255.0) as float32, (200.0 / 255.0) as float32,
			(90.0 / 255.0) as float32, 1.0));
		s.add(keyed);
	}
	return s;
}

function imagePremultipliedStyle(): Scene2D {
	const s = Scene2D.create(DARK);
	const size: float32 = PREMULTIPLIED_SIZE as float32;
	for (let k: int32 = 0; k < 2; k++) {
		s.add(styledImage(s, alphaRampTile(false, k == 1),
			PREMULTIPLIED_X + (k as float32) * PREMULTIPLIED_SHIFT, PREMULTIPLIED_Y, size, size,
			ObjectFit.Fill, CornerRadii.uniform(10.0), true));
	}
	return s;
}

function imageScaleGrid(): Scene2D {
	const s = Scene2D.create(DARK);
	const nine = s.scaleGrid(sheet(), 36.0, 36.0, 36.0, 36.0).at(14.0, 14.0);
	nine.setSize(220.0, 120.0);
	s.add(nine);
	return s;
}

// Edges that repeat beside a middle that stretches, and a middle that repeats, both cut at the end.
function imageScaleGridRepeat(): Scene2D {
	const s = Scene2D.create(DARK);
	const edges = s.add(s.scaleGrid(sheet(), 36.0, 36.0, 36.0, 36.0).at(10.0, 14.0));
	edges.setSize(110.0, 130.0).setGridRepeat(true, false);
	const all = s.add(s.scaleGrid(sheet(), 36.0, 36.0, 36.0, 36.0).at(134.0, 14.0));
	all.setSize(110.0, 130.0).setGridRepeat(true, true);
	return s;
}

function laneList(s: Scene2D, x: float32, promise: boolean): NodeRef {
	const t = sheet();
	const icon: Tile = { ...t.sub(0.0, 0.0, t.texW * 0.5, t.texH * 0.5), w: 14.0, h: 14.0 };
	const list = s.add(s.group().at(x, LANES_Y));
	for (let k: int32 = 0; k < 7; k++) {
		const shade: Color = k % 2 == 0 ? rgba(0.22, 0.26, 0.34, 1.0) : rgba(0.16, 0.19, 0.25, 1.0);
		const row = s.rect(LANES_W, 18.0, shade).at(0.0, (k as float32) * 20.0);
		row.setBoxStyle(BoxStyle.create(CornerRadii.uniform(4.0), BorderWidths.uniform(1.0),
			rgba(0.4, 0.5, 0.7, 1.0)));
		row.addChild(s.sprite(icon).at(3.0, 2.0));
		row.addChild(s.label(`row ${k}`, 11.0, rgba(0.86, 0.90, 0.98, 1.0)).at(22.0, 2.0));
		list.addChild(row);
	}
	list.setNoOverlap(promise);
	return list;
}

function orderNoOverlapLanes(): Scene2D {
	const s = Scene2D.create(DARK);
	laneList(s, LANES_X, true);
	laneList(s, LANES_X + LANES_SHIFT, false);
	return s;
}

// Two opaque boxes over the whole window open the list, so the pass is cleared to the second's
// colour and draws neither; the translucent one blends over that clear.
function orderOpeningFill(): Scene2D {
	const s = Scene2D.create(DARK);
	s.add(s.mask(256.0, 160.0)).addChild(s.rect(256.0, 160.0, rgba(0.86, 0.24, 0.22, 1.0)));
	s.add(s.rect(264.0, 168.0, rgba(0.07, 0.45, 0.61, 1.0)).at(-4.0, -4.0));
	s.add(s.sprite(sheet().sub(0.0, 0.0, 64.0, 64.0)).at(20.0, 20.0));
	s.add(s.rect(150.0, 80.0, rgba(0.95, 0.78, 0.30, 0.37)).at(60.5, 50.5));
	return s;
}

function tileCellAt(x: float32, y: float32, t: Tile, color: Color): TileCell {
	return { x: x, y: y, tile: t, color: color, scaleX: 1.0, scaleY: 1.0, rotation: 0.0, skew: 0.0 };
}

function imageTileGroup(): Scene2D {
	const s = Scene2D.create(DARK);
	const t = sheet();
	const white = rgba(1.0, 1.0, 1.0, 1.0);
	const topLeft: Tile = { ...t.sub(0.0, 0.0, t.texW * 0.5, t.texH * 0.5), w: 40.0, h: 40.0 };
	const topRight: Tile = {
		...t.sub(t.texW * 0.5, 0.0, t.texW * 0.5, t.texH * 0.5), w: 40.0, h: 40.0,
	};
	const bottomLeft: Tile = {
		...t.sub(0.0, t.texH * 0.5, t.texW * 0.5, t.texH * 0.5), w: 40.0, h: 40.0,
	};
	const whole: Tile = { ...t, w: 40.0, h: 40.0 };
	const plain: Tile = whiteTile(40.0, 40.0);
	const cells: TileCell[] = [
		tileCellAt(0.0, 0.0, topLeft, white),
		tileCellAt(44.0, 0.0, topRight, rgba(1.0, 0.6, 0.6, 1.0)),
		tileCellAt(88.0, 0.0, plain, rgba(0.3, 0.8, 0.4, 1.0)),
		tileCellAt(132.0, 0.0, bottomLeft, rgba(0.6, 0.8, 1.0, 1.0)),
		tileCellAt(176.0, 0.0, whole, white),
		{ ...tileCellAt(40.0, 80.0, { ...whole, dx: -20.0, dy: -20.0 }, white),
			scaleX: 1.2, scaleY: 1.2, rotation: 0.5 },
		{ ...tileCellAt(80.0, 64.0, plain, rgba(1.0, 0.6, 0.2, 0.7)), scaleX: 2.0, scaleY: 0.5 },
		tileCellAt(176.0, 56.0, topLeft.flipX(), white),
		tileCellAt(0.0, 0.0, { ...plain, w: 220.0, h: 110.0 }, rgba(1.0, 0.0, 0.0, 1.0)),
	];
	const map = s.add(s.tileGroup()).at(12.0, 12.0);
	map.setColor(rgba(1.0, 0.95, 0.9, 1.0));
	map.setTiles(cells);
	map.setRange(0, map.count() - 1);
	return s;
}

// ===== filter/ — built, but not in tests/golden/table.ms until P1 =====
// Nothing here can be captured today. drawFiltered (render.ms:216-283) calls beginRT while
// the swapchain pass is open; a debug build trips sokol's `!_sg.cur_pass.valid` assertion
// and aborts, and a release build presents a frame that is nothing but the clear colour —
// the siblings drawn before and after the filtered node disappear with it. The path has
// never had a caller: no example and no test sets NodeRef.filter (src/test/nodeCheck.ms only
// builds the Filter structs). P1 hoists per-target command lists and adds these rows.
//
// Today's filter path: only children enter the render target, alpha is applied twice under
// Blur, the target is screen-space at DPI 1, and the nested pass drops the pending vertex
// batch (VOID2D.md "Known defects"). These four rows are what P1 has to move, and nothing
// else may move with them.

function filterSubject(s: Scene2D): NodeRef {
	const g = s.graphics();
	g.fillRoundedRect(0.0, 0.0, 90.0, 60.0, 14.0, rgba(1.0, 0.82, 0.35, 1.0));
	g.fillEllipse(45.0, 30.0, 22.0, 14.0, rgba(0.30, 0.20, 0.55, 1.0));
	return g;
}

function filterHost(s: Scene2D, x: float32, y: float32): NodeRef {
	const host = s.rect(0.0, 0.0, rgba(0.0, 0.0, 0.0, 0.0)).at(x, y);
	host.addChild(filterSubject(s));
	return host;
}

// ===== shader/ — an app's PixelColor segment on a drawable and as a filter step (h2d
// Drawable.addShader, h2d.filter.Shader). Both segments are arithmetic on a premultiplied colour.
when (voidCpu) {
	// table.ms sceneExclusion names these rows, so no process of a CPU build draws them.
	function shaderDrawable(): Scene2D { return Scene2D.create(DARK); }
	function shaderFilterScene(): Scene2D { return Scene2D.create(DARK); }
	function shaderFilterOffsetsScene(): Scene2D { return Scene2D.create(DARK); }
	function shaderTextureScene(): Scene2D { return Scene2D.create(DARK); }
	function shaderFilterReachScene(): Scene2D { return Scene2D.create(DARK); }
	function mixedVoid3dTarget(): Scene2D { return Scene2D.create(DARK); }
	function mixedVoid3dTranslucentTarget(): Scene2D { return Scene2D.create(DARK); }
} else {
	import { mixedVoid3dTarget, mixedVoid3dTranslucentTarget } from "./mixedScenes";

	struct GoldenTint {
		tint: Vec4f;
		amount: float32;
	}

	struct GoldenTintBindings {
		goldenTint: GoldenTint;
	}

	function goldenTinted(pixel: PixelColor, b: GoldenTintBindings): PixelColor {
		const target: Vec4f = b.goldenTint.tint * pixel.color.w;
		return { color: pixel.color + (target - pixel.color) * b.goldenTint.amount, uv: pixel.uv };
	}

	function goldenInverted(pixel: PixelColor): PixelColor {
		const c: Vec4f = pixel.color;
		return { color: vec4f(c.w - c.x, c.w - c.y, c.w - c.z, c.w), uv: pixel.uv };
	}

	shader2d(goldenTint, goldenTinted);
	shader2d(goldenInvert, goldenInverted);

	function goldenTintBlock(r: float32, g: float32, b: float32, amount: float32): float32[] {
		const params: GoldenTint = { tint: vec4f(r, g, b, 1.0), amount: amount };
		const block: float32[] = zeroFloats(uniformSize<GoldenTint>() / 4);
		writeUniform<GoldenTint>(block, 0, params);
		return block;
	}

	// The same three drawables twice, the right copy of each through an app shader: a Graphics
	// mesh (vertex program), a sprite (sprite program) and a bordered box (UI program).
	function shaderDrawable(): Scene2D {
		const s = Scene2D.create(DARK);
		s.add(filterSubject(s).at(16.0, 12.0));
		s.add(filterSubject(s).at(140.0, 12.0)).setShader(goldenTint,
			goldenTintBlock(0.20, 0.45, 1.0, 0.6));
		s.add(s.sprite(sheet().sub(0.0, 0.0, 64.0, 64.0)).at(16.0, 86.0));
		s.add(s.sprite(sheet().sub(0.0, 0.0, 64.0, 64.0)).at(90.0, 86.0)).setShader(goldenInvert, []);
		const card = s.add(s.rect(60.0, 50.0, rgba(0.25, 0.55, 0.95, 1.0)).at(176.0, 92.0));
		card.setBoxStyle(BoxStyle.create(
			CornerRadii.uniform(9.0),
			BorderWidths.uniform(2.0),
			rgba(0.95, 0.95, 1.0, 1.0),
		));
		card.setShader(goldenTint, goldenTintBlock(1.0, 0.30, 0.10, 0.5));
		return s;
	}

	// A Shader step alone, and one after a blur, each composited like a Blur step.
	function shaderFilterScene(): Scene2D {
		const s = Scene2D.create(DARK);
		const inverted = filterHost(s, 20.0, 40.0);
		inverted.setFilter(shaderFilter(goldenInvert, []));
		s.add(inverted);
		const tinted = filterHost(s, 140.0, 40.0);
		tinted.setFilters([
			blurFilter(3.0),
			shaderFilter(goldenTint, goldenTintBlock(0.10, 0.90, 0.40, 0.7)),
		]);
		s.add(tinted);
		return s;
	}

	struct GoldenTextureBindings {
		goldenTex: Texture2d;
		goldenSmp: Sampler;
	}

	function goldenTextured(pixel: PixelColor, b: GoldenTextureBindings): PixelColor {
		const t: Vec4f = textureSample(b.goldenTex, b.goldenSmp, pixel.uv);
		return { color: vec4f(pixel.color.x * t.x, pixel.color.y * t.y, pixel.color.z * t.z,
			pixel.color.w), uv: pixel.uv };
	}

	shader2d(goldenTexture, goldenTextured);

	function quadrantSource(): TextureSource {
		const texels: Vec<uint32> = [
			packTexel(255, 40, 40, 255), packTexel(255, 40, 40, 255),
			packTexel(40, 255, 40, 255), packTexel(40, 255, 40, 255),
			packTexel(255, 40, 40, 255), packTexel(255, 40, 40, 255),
			packTexel(40, 255, 40, 255), packTexel(40, 255, 40, 255),
			packTexel(40, 40, 255, 255), packTexel(40, 40, 255, 255),
			packTexel(255, 255, 40, 255), packTexel(255, 255, 40, 255),
			packTexel(40, 40, 255, 255), packTexel(40, 40, 255, 255),
			packTexel(255, 255, 40, 255), packTexel(255, 255, 40, 255),
		];
		const made: Result<Texture, TextureError> = Texture.fromPixels(texels, 4, 4, true);
		if (!made.ok) {
			console.log(`FAIL golden: a 4x4 texture was refused, ${made.error.toString()}`);
			unreachable;
		}
		return { texture: made.value, target: null, madeView: NO_VIEW };
	}

	function shaderTextureScene(): Scene2D {
		const s = Scene2D.create(DARK);
		const art: TextureSource = quadrantSource();
		s.add(s.sprite(sheet().sub(0.0, 0.0, 64.0, 64.0)).at(16.0, 86.0));
		s.add(s.sprite(sheet().sub(0.0, 0.0, 64.0, 64.0)).at(90.0, 86.0)).setShader(goldenTexture, [], [art]);
		const card = s.add(s.rect(60.0, 50.0, rgba(0.95, 0.85, 0.40, 1.0)).at(176.0, 92.0));
		card.setBoxStyle(BoxStyle.create(
			CornerRadii.uniform(9.0),
			BorderWidths.uniform(2.0),
			rgba(0.95, 0.95, 1.0, 1.0),
		));
		card.setShader(goldenTexture, [], [art]);
		s.add(filterSubject(s).at(16.0, 12.0));
		s.add(filterSubject(s).at(140.0, 12.0)).setShader(goldenTexture, [], [art]);
		return s;
	}

	struct GoldenOffset {
		step: Vec4f;
	}

	struct GoldenOffsetBindings {
		goldenOffset: GoldenOffset;
		goldenInput: Texture2d;
		goldenInputSmp: Sampler;
	}

	function goldenOffsets(pixel: PixelColor, b: GoldenOffsetBindings): PixelColor {
		const d: Vec4f = b.goldenOffset.step;
		const left: Vec4f = textureSample(b.goldenInput, b.goldenInputSmp, pixel.uv - vec2f(d.x, d.y));
		const right: Vec4f = textureSample(b.goldenInput, b.goldenInputSmp, pixel.uv + vec2f(d.x, d.y));
		return { color: (left + right) * 0.5, uv: pixel.uv };
	}

	shader2d(goldenOffset, goldenOffsets);

	function shaderFilterOffsetsScene(): Scene2D {
		const s = Scene2D.create(DARK);
		s.add(filterHost(s, 20.0, 40.0));
		const host = filterHost(s, 140.0, 40.0);
		const params: GoldenOffset = { step: vec4f(0.04, 0.0, 0.0, 0.0) };
		const block: float32[] = zeroFloats(uniformSize<GoldenOffset>() / 4);
		writeUniform<GoldenOffset>(block, 0, params);
		host.setFilter(shaderFilter(goldenOffset, block, [], 0));
		s.add(host);
		return s;
	}

	struct GoldenHaloBindings {
		goldenOffset: GoldenOffset;
		goldenHalo: Texture2d;
		goldenHaloSmp: Sampler;
		goldenSharp: Texture2d;
		goldenSharpSmp: Sampler;
	}

	function goldenHaloed(pixel: PixelColor, b: GoldenHaloBindings): PixelColor {
		const d: Vec4f = b.goldenOffset.step;
		const halo: Vec4f = textureSample(b.goldenHalo, b.goldenHaloSmp, pixel.uv - vec2f(d.x, d.y));
		const sharp: Vec4f = textureSample(b.goldenSharp, b.goldenSharpSmp, pixel.uv);
		return { color: sharp + vec4f(halo.w, halo.w * 0.6, 0.0, halo.w) * (1.0 - sharp.w), uv: pixel.uv };
	}

	shader2d(goldenHalo, goldenHaloed);

	// A blurred copy thrown past the blur's own padding by the step's reach, under the unfiltered
	// picture. The left host has no reach, so its halo stops at the padding.
	function shaderFilterReachScene(): Scene2D {
		const s = Scene2D.create(DARK);
		const params: GoldenOffset = { step: vec4f(0.12, 0.12, 0.0, 0.0) };
		const block: float32[] = zeroFloats(uniformSize<GoldenOffset>() / 4);
		writeUniform<GoldenOffset>(block, 0, params);
		const near = filterHost(s, 20.0, 40.0);
		near.setFilters([blurFilter(3.0), shaderFilter(goldenHalo, block, [], 0, [], 1)]);
		s.add(near);
		const far = filterHost(s, 140.0, 40.0);
		far.setFilters([blurFilter(3.0), shaderFilter(goldenHalo, block, [], 0, [], 1).withReach(12.0)]);
		s.add(far);
		return s;
	}
}

function filterBlur(): Scene2D {
	const s = Scene2D.create(DARK);
	const host = filterHost(s, 40.0, 40.0);
	host.setFilter(blurFilter(6.0));
	const card = host.addChild(
		s.rect(40.0, 26.0, rgba(0.25, 0.55, 0.95, 1.0)).at(95.0, 14.0),
	);
	card.setBoxStyle(BoxStyle.create(
		CornerRadii.uniform(7.0),
		BorderWidths.uniform(1.0),
		rgba(0.85, 0.92, 1.0, 1.0),
	).castShadow(rgba(0.0, 0.0, 0.0, 0.7), 5.0, 8.0, 4.0));
	s.add(host);
	return s;
}

function filterGlow(): Scene2D {
	const s = Scene2D.create(DARK);
	const host = filterHost(s, 40.0, 40.0);
	host.setFilter(glowFilter(rgba(1.0, 0.70, 0.25, 1.0), 8.0, 1.8));
	s.add(host);
	return s;
}

// A filtered group at alpha != 1, with the shadow thrown far enough that it never touches the
// subject's interior. The interior is then the sharp original alone, at the accumulated alpha,
// and its value is arithmetic: 0.5 * subject + 0.5 * DARK if the alpha is applied once, and
// 0.25 * subject + 0.75 * DARK if it is applied twice.
//
// It exists because the four filter scenes that shipped with the filter commit could not tell
// those apart: filter/glow and filter/dropShadow use a host at alpha 1, and filter/groupOpacity
// goes through blurFilter(0.0), which is the one branch that was already right. The Glow and
// DropShadow branch squared the alpha for a whole phase with five filter goldens green.
// A filtered node whose PREVIOUS SIBLING left a colour matrix and a nearest-repeat sampler
// behind. Both are sticky emitter state, so before P1's review the filter's composite and its
// downsample steps inherited them: the blur came out grayscale and point-sampled, which also
// turns guardrail 3's "downsample by 2^k then blur at one texel" back into a comb. Nothing
// covered it, because every other filter scene has the filter first or alone.
function filterAfterTintedSibling(): Scene2D {
	const s = Scene2D.create(DARK);
	const tinted = s.rect(60.0, 40.0, rgba(0.95, 0.35, 0.30, 1.0)).at(10.0, 10.0);
	tinted.setColorMatrix(colorMatrixGrayscale(1.0));
	tinted.setSmooth(Smooth.Off);
	tinted.setTileWrap(true);
	s.add(tinted);
	const host = filterHost(s, 90.0, 40.0);
	host.setFilter(blurFilter(6.0));
	s.add(host);
	return s;
}

// A Mask inside a filtered subtree, at DPI 1.5. The target is allocated in device pixels
// while its viewport stays logical, so the exact Mask edges and the blur retain 1.5× density.
function filterMaskAtDpi(): Scene2D {
	const s = Scene2D.create(DARK);
	const host = s.rect(0.0, 0.0, rgba(0.0, 0.0, 0.0, 0.0)).at(16.0, 12.0);
	host.setFilter(blurFilter(2.0));
	const m = s.mask(60.0, 40.0);
	m.addChild(s.rect(120.0, 90.0, rgba(0.95, 0.80, 0.35, 1.0)).at(0.0, 0.0));
	host.addChild(m);
	s.add(host);
	return s;
}

function filterMaskHost(s: Scene2D, x: float32, y: float32): NodeRef {
	const host = s.add(s.rect(0.0, 0.0, rgba(0.0, 0.0, 0.0, 0.0)).at(x, y));
	host.addChild(s.graphics()).fillCheckerRect(0.0, 0.0, 90.0, 70.0,
		rgba(0.16, 0.17, 0.20, 1.0), rgba(0.82, 0.84, 0.88, 1.0), 9.0);
	return host;
}

function filterMaskEllipse(s: Scene2D, x: float32, y: float32, alpha: float32): NodeRef {
	const m = s.add(s.graphics().at(x, y)).setVisible(false);
	m.fillEllipse(45.0, 35.0, 40.0, 28.0, rgba(1.0, 1.0, 1.0, alpha));
	return m;
}

// filter/mask: the Mask filter in the render-target form. Hidden mask nodes, each before the node it
// masks: a hard ellipse over a checker, the same ellipse at alpha 0.4 with smoothAlpha off (any
// coverage keeps the pixel, so it reads like the first) and on (the checker shows at 0.4), a rotated
// rounded mask over an upright host, and a chain of Mask then Glow.
function filterMask(): Scene2D {
	const s = Scene2D.create(DARK);
	const hard = filterMaskEllipse(s, 12.0, 12.0, 1.0);
	filterMaskHost(s, 12.0, 12.0).setFilter(hard.asMaskFilter(false));
	const thin = filterMaskEllipse(s, 120.0, 12.0, 0.4);
	filterMaskHost(s, 120.0, 12.0).setFilter(thin.asMaskFilter(true));
	const thinHard = filterMaskEllipse(s, 228.0, 12.0, 0.4);
	filterMaskHost(s, 228.0, 12.0).setFilter(thinHard.asMaskFilter(false));

	const turned = s.add(s.graphics().at(60.0, 150.0)).setVisible(false);
	turned.setRotation(0.5);
	turned.fillRoundedRect(-35.0, -25.0, 70.0, 50.0, 16.0, rgba(1.0, 1.0, 1.0, 1.0));
	const host = filterMaskHost(s, 25.0, 115.0);
	host.setFilter(turned.asMaskFilter(false));

	const ring = s.add(s.graphics().at(180.0, 100.0)).setVisible(false);
	ring.fillRing(45.0, 35.0, 36.0, 18.0, 0.0, 6.2831855, rgba(1.0, 1.0, 1.0, 1.0));
	filterMaskHost(s, 180.0, 100.0).setFilters([
		ring.asMaskFilter(false),
		glowFilter(rgba(0.95, 0.60, 0.20, 1.0), 5.0, 1.5),
	]);
	return s;
}

function filterDropShadowAlpha(): Scene2D {
	const s = Scene2D.create(DARK);
	const host = s.rect(0.0, 0.0, rgba(0.0, 0.0, 0.0, 0.0)).at(20.0, 20.0);
	host.setAlpha(0.5);
	host.setFilter(dropShadowFilter(rgba(0.10, 0.10, 0.16, 1.0), 4.0, 60.0, 60.0));
	host.addChild(s.rect(80.0, 50.0, rgba(0.95, 0.80, 0.35, 1.0)));
	s.add(host);
	return s;
}

function filterDropShadow(): Scene2D {
	const s = Scene2D.create(LIGHT);
	const host = filterHost(s, 40.0, 36.0);
	host.setFilter(dropShadowFilter(rgba(0.08, 0.08, 0.14, 1.0), 7.0, 10.0, 12.0));
	s.add(host);
	return s;
}

// Group opacity over overlapping children: h2d composites the group once, so the overlap
// does not darken. Today alpha multiplies down the tree and each child blends on its own.
// The right-hand pair goes through a zero-radius filter, which is the render-target path,
// so the two halves of the row show the divergence side by side.
function filterGroupOpacity(): Scene2D {
	const s = Scene2D.create(DARK);
	const direct = s.rect(0.0, 0.0, rgba(0.0, 0.0, 0.0, 0.0)).at(30.0, 30.0);
	direct.setAlpha(0.5);
	direct.addChild(s.rect(90.0, 70.0, rgba(0.95, 0.35, 0.30, 1.0)));
	direct.addChild(s.rect(90.0, 70.0, rgba(0.30, 0.75, 0.95, 1.0)).at(45.0, 25.0));
	const targeted = s.rect(0.0, 0.0, rgba(0.0, 0.0, 0.0, 0.0)).at(150.0, 30.0);
	targeted.setAlpha(0.5);
	targeted.setFilter(blurFilter(0.0));
	targeted.addChild(s.rect(90.0, 70.0, rgba(0.95, 0.35, 0.30, 1.0)));
	targeted.addChild(s.rect(90.0, 70.0, rgba(0.30, 0.75, 0.95, 1.0)).at(45.0, 25.0));
	s.add(direct);
	s.add(targeted);
	return s;
}

function effectOnUiKinds(s: Scene2D, shift: float32, effect: boolean): void {
	const white: Color = rgba(1.0, 1.0, 1.0, 1.0);
	const card = s.rect(48.0, 22.0, rgba(0.90, 0.50, 0.20, 1.0)).at(8.0 + shift, 6.0);
	card.setBoxStyle(BoxStyle.create(
		CornerRadii.uniform(6.0), BorderWidths.uniform(2.0), rgba(0.20, 0.60, 0.90, 1.0),
	));
	const line = s.underline(56.0, 3.0, rgba(0.90, 0.30, 0.20, 1.0), true).at(64.0 + shift, 12.0);
	const band = s.selection(80.0, 18.0, rgba(0.20, 0.50, 0.90, 0.65), -6.0, 58.0, 12.0, 92.0)
		.at(16.0 + shift, 34.0);
	const runs: TextRun[] = [
		decoratedRun(3, rgba(0.78, 0.55, 0.95, 1.0)),
		{ ...decoratedRun(7, rgba(0.86, 0.90, 0.98, 1.0)), underline: rgba(0.45, 0.80, 0.95, 1.0) },
	];
	const label = s.label("let x = 4;", 14.0, white).setTextRuns(runs).at(8.0 + shift, 60.0);
	label.setSelectionRange({ start: 4, length: 1 }, rgba(0.30, 0.50, 0.90, 0.50));
	label.setCursorBlinkTime(0.0);
	label.setCursorIndex(9, rgba(1.0, 0.85, 0.30, 1.0));
	const image = s.sprite(alphaRampTile(false, false)).at(8.0 + shift, 88.0);
	image.setSize(80.0, 32.0);
	image.setImageStyle(imageStyle(CornerRadii.uniform(6.0), false, ObjectFit.Fill));
	if (effect) {
		const grey = colorMatrixGrayscale(1.0);
		card.setColorMatrix(grey);
		line.setColorMatrix(grey);
		band.setColorMatrix(grey);
		label.setColorMatrix(grey);
		image.setColorMatrix(grey);
	}
	s.add(card);
	s.add(line);
	s.add(band);
	s.add(label);
	s.add(image);
}

function primEffectOnUi(): Scene2D {
	const s = Scene2D.create(rgba(0.10, 0.10, 0.10, 1.0));
	effectOnUiKinds(s, 0.0, false);
	effectOnUiKinds(s, EFFECT_UI_SHIFT, true);
	return s;
}

function sdfText(scene: string): Scene2D {
	const s = Scene2D.create(DARK);
	const color: Color = rgba(SDF_TEXT_R, SDF_TEXT_G, SDF_TEXT_B, 1.0);
	for (const c of sdfLabelCases()) {
		if (c.scene != scene) { continue; }
		const label = s.label(c.text, c.size, color).at(c.x, c.y);
		s.add(label.setRotation(c.rotation).setScale(c.zoom));
	}
	return s;
}

function textSdfRotated(): Scene2D { return sdfText(SDF_ROTATED_SCENE); }
function textSdfZoom4(): Scene2D { return sdfText(SDF_ZOOM_SCENE); }
function textSdfScaleDown(): Scene2D { return sdfText(SDF_SCALE_DOWN_SCENE); }

function textSdfColorEffect(): Scene2D {
	const s = Scene2D.create(DARK);
	const color: Color = rgba(SDF_TEXT_R, SDF_TEXT_G, SDF_TEXT_B, 1.0);
	const plain = s.label(SDF_EFFECT_TEXT, SDF_EFFECT_SIZE, color).at(SDF_EFFECT_X, SDF_EFFECT_Y);
	s.add(plain.setRotation(SDF_EFFECT_ROTATION));
	const keyed = s.label(SDF_EFFECT_TEXT, SDF_EFFECT_SIZE, color)
		.at(SDF_EFFECT_X + SDF_EFFECT_SHIFT, SDF_EFFECT_Y);
	keyed.setColorKey(rgba(0.0, 0.0, 0.0, 1.0));
	s.add(keyed.setRotation(SDF_EFFECT_ROTATION));
	const tinted = s.label(SDF_EFFECT_TEXT, SDF_EFFECT_SIZE, color)
		.at(SDF_EFFECT_X, SDF_EFFECT_ADD_Y);
	tinted.setColorAdd(rgba(0.35, 0.0, 0.0, 0.0));
	s.add(tinted.setRotation(SDF_EFFECT_ROTATION));
	return s;
}

const OUTLINE_FILL: Color = { r: 0.86, g: 0.90, b: 0.98, a: 1.0 };
const OUTLINE_INK: Color = { r: OUTLINE_INK_R, g: OUTLINE_INK_G, b: OUTLINE_INK_B, a: 1.0 };
const OUTLINE_PANEL: Color = { r: 0.80, g: 0.82, b: 0.86, a: 1.0 };
const OUTLINE_DARK_TEXT: Color = { r: 0.08, g: 0.09, b: 0.12, a: 1.0 };
const OUTLINE_WHITE: Color = { r: 1.0, g: 1.0, b: 1.0, a: 1.0 };
const OUTLINE_GREY: Color = { r: 0.35, g: 0.35, b: 0.35, a: 1.0 };

function outlined(
	s: Scene2D,
	text: string,
	size: float32,
	x: float32,
	y: float32,
	fill: Color,
	width: float32,
	ink: Color,
): NodeRef {
	const n = s.label(text, size, fill).at(x, y);
	when (voidTextOutline) { n.setOutline(width, ink); }
	return s.add(n);
}

function textOutline(): Scene2D {
	const s = Scene2D.create(DARK);
	outlined(s, "Outline 13 px", 13.0, 12.0, 14.0, OUTLINE_FILL, 2.0, OUTLINE_INK);
	outlined(s, "Outline 26", 26.0, 12.0, 40.0, OUTLINE_FILL, 3.0, OUTLINE_INK);
	s.add(s.rect(320.0, 100.0, OUTLINE_PANEL).at(0.0, 100.0));
	outlined(s, "Dark on light 13", 13.0, 12.0, 114.0, OUTLINE_DARK_TEXT, 1.5, OUTLINE_WHITE);
	outlined(s, "Dark 26", 26.0, 12.0, 140.0, OUTLINE_DARK_TEXT, 2.0, OUTLINE_WHITE);
	return s;
}

function textOutlineTight(): Scene2D {
	const s = Scene2D.create(DARK);
	outlined(s, "Tightly spaced", 26.0, 12.0, 10.0, OUTLINE_FILL, 4.0, OUTLINE_INK)
		.setLetterSpacing(-4.0);
	outlined(s, "tight 13 px", 13.0, 12.0, 64.0, OUTLINE_FILL, 2.0, OUTLINE_INK)
		.setLetterSpacing(-1.5);
	return s;
}

function textOutlineAlpha(): Scene2D {
	const s = Scene2D.create(DARK);
	const veil: Color = rgba(OUTLINE_INK.r, OUTLINE_INK.g, OUTLINE_INK.b, 0.5);
	outlined(s, "Translucent", 26.0, 12.0, 12.0, OUTLINE_FILL, 3.0, veil);
	outlined(s, "Node alpha", 26.0, 12.0, 52.0, OUTLINE_FILL, 3.0, OUTLINE_INK).setAlpha(0.5);
	const group = s.rect(0.0, 0.0, rgba(0.0, 0.0, 0.0, 0.0)).at(12.0, 100.0);
	group.setAlpha(0.5);
	group.setFilter(blurFilter(0.0));
	const inner = s.label("Group 26", 26.0, OUTLINE_FILL);
	when (voidTextOutline) { inner.setOutline(3.0, OUTLINE_INK); }
	group.addChild(inner);
	s.add(group);
	return s;
}

function textOutlineRuns(): Scene2D {
	const s = Scene2D.create(DARK);
	const keyword: Color = rgba(0.78, 0.55, 0.95, 1.0);
	const runs: TextRun[] = [
		decoratedRun(3, keyword),
		decoratedRun(1, OUTLINE_FILL),
		{
			...decoratedRun(5, rgba(0.98, 0.85, 0.45, 1.0)),
			background: rgba(0.30, 0.34, 0.46, 1.0),
		},
		decoratedRun(6, OUTLINE_FILL),
	];
	const code = outlined(s, "let total = 42;", 18.0, 12.0, 10.0, OUTLINE_WHITE, 2.0, OUTLINE_INK);
	code.setTextRuns(runs);
	const lines: TextRun[] = [
		{ ...decoratedRun(6, OUTLINE_FILL), strikethrough: rgba(0.95, 0.60, 0.40, 1.0) },
		decoratedRun(5, OUTLINE_FILL),
		{ ...decoratedRun(10, OUTLINE_FILL), underline: rgba(0.45, 0.80, 0.95, 1.0) },
	];
	const marked = outlined(
		s, "struck and underlined", 18.0, 12.0, 56.0, OUTLINE_WHITE, 2.0, OUTLINE_INK,
	);
	marked.setTextRuns(lines);
	return s;
}

function outlineEffectPair(s: Scene2D, shift: float32, effect: boolean): void {
	const x: float32 = 12.0 + shift;
	const first = outlined(s, "Effect 18", 18.0, x, 12.0, OUTLINE_WHITE, 2.0, OUTLINE_GREY);
	const second = outlined(s, "Fx 26", 26.0, x, 44.0, OUTLINE_WHITE, 3.0, OUTLINE_GREY);
	if (effect) {
		const grey = colorMatrixGrayscale(1.0);
		first.setColorMatrix(grey);
		second.setColorMatrix(grey);
	}
}

function textOutlineColorEffect(): Scene2D {
	const s = Scene2D.create(DARK);
	outlineEffectPair(s, 0.0, false);
	outlineEffectPair(s, OUTLINE_EFFECT_SHIFT, true);
	return s;
}

function sdfOutlineText(scene: string): Scene2D {
	const s = Scene2D.create(rgba(OUTLINE_BG_R, OUTLINE_BG_G, OUTLINE_BG_B, 1.0));
	const color: Color = rgba(SDF_TEXT_R, SDF_TEXT_G, SDF_TEXT_B, 1.0);
	for (const c of outlineSdfLabelCases()) {
		if (c.scene != scene) { continue; }
		const label = s.label(c.text, c.size, color).at(c.x, c.y);
		when (voidTextOutline) { label.setOutline(OUTLINE_SDF_WIDTH, OUTLINE_INK); }
		s.add(label.setRotation(c.rotation).setScale(c.zoom));
	}
	return s;
}

function textOutlineSdfRotated(): Scene2D { return sdfOutlineText(OUTLINE_SDF_ROTATED_SCENE); }
function textOutlineSdfZoom4(): Scene2D { return sdfOutlineText(OUTLINE_SDF_ZOOM_SCENE); }
function textOutlineSdfScaleDown(): Scene2D { return sdfOutlineText(OUTLINE_SDF_SCALE_DOWN_SCENE); }
function textOutlineSdfSeam(): Scene2D { return sdfOutlineText(OUTLINE_SDF_SEAM_SCENE); }

const ICON_SOURCE: string = `<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" ` +
	`viewBox="0 0 24 24" fill="none" stroke="#000" stroke-width="2" stroke-linecap="round" ` +
	`stroke-linejoin="round"><circle cx="12" cy="12" r="9"/><path d="M8 12.5 L11 15.5 L16 9"/>` +
	`</svg>`;
const ICON_SIZES: float32[] = [16.0, 24.0, 32.0];
const ICON_TINT_COUNT: int32 = 5;
const ICON_TURN: float32 = 0.5236;

function goldenIcon(): IconId {
	const r = registerIcon(ICON_SOURCE);
	if (!r.ok) {
		console.log(`icon/tinted: the icon was refused, ${r.error.what}`);
		unreachable;
	}
	return r.value;
}

function iconTinted(): Scene2D {
	const s = Scene2D.create(DARK);
	const id: IconId = goldenIcon();
	const white: Color = rgba(0.92, 0.94, 0.98, 1.0);
	let x: float32 = 12.0;
	for (const size of ICON_SIZES) {
		s.add(s.icon(id, size, size, white).at(x, 12.0));
		x = x + size + 14.0;
	}
	const tints: Color[] = [
		rgba(0.95, 0.35, 0.30, 1.0),
		rgba(0.30, 0.75, 0.45, 1.0),
		rgba(0.35, 0.55, 0.95, 1.0),
		rgba(0.95, 0.80, 0.25, 1.0),
		rgba(1.0, 1.0, 1.0, 0.4),
	];
	for (let k: int32 = 0; k < ICON_TINT_COUNT; k++) {
		const left: float32 = 12.0 + (k as float32) * 40.0;
		if (k == ICON_TINT_COUNT - 1) {
			s.add(s.rect(32.0, 32.0, rgba(0.85, 0.30, 0.55, 1.0)).at(left - 4.0, 52.0));
		}
		s.add(s.icon(id, 24.0, 24.0, tints[k]).at(left, 56.0));
	}
	const turned = s.add(s.icon(id, 24.0, 24.0, white).at(12.0, 104.0));
	turned.setPivot(12.0, 12.0);
	turned.setRotation(ICON_TURN);
	const window = s.add(s.mask(20.0, 20.0).at(52.0, 100.0));
	window.addChild(s.icon(id, 32.0, 32.0, white).at(-6.0, -6.0));
	const faded = s.add(s.group().at(100.0, 100.0));
	faded.setAlpha(0.5);
	faded.addChild(s.icon(id, 24.0, 24.0, rgba(0.95, 0.35, 0.30, 1.0)));
	faded.addChild(s.icon(id, 24.0, 24.0, rgba(0.35, 0.55, 0.95, 1.0)).at(12.0, 6.0));
	return s;
}

const OVERLAY_BACKDROP: Color[] = [
	rgba(0.85, 0.30, 0.30, 1.0),
	rgba(0.95, 0.80, 0.25, 1.0),
	rgba(0.30, 0.75, 0.45, 1.0),
	rgba(0.35, 0.55, 0.95, 1.0),
	rgba(0.90, 0.90, 0.95, 1.0),
	rgba(0.10, 0.10, 0.12, 1.0),
];

function overlayScene(width: float32, rowHeight: float32, full: boolean): Scene2D {
	const s = Scene2D.create(DARK);
	for (let k: int32 = 0; k < (OVERLAY_BACKDROP.length as int32); k++) {
		const top: float32 = rowHeight * 0.5 + (k as float32) * rowHeight * 1.5;
		s.add(s.rect(width, rowHeight, OVERLAY_BACKDROP[k]).at(0.0, top));
	}
	when (voidProfiler) {
		profilerOverlayFeed(fixtureProfiler(), FIXTURE_BACKEND);
		profilerOverlaySetMode(full ? OverlayMode.Full : OverlayMode.Minimal);
	} else {
		console.log("ui/profilerOverlay: the scene needs a build with -d:voidProfiler");
		unreachable;
	}
	return s;
}

function uiProfilerOverlayFull(): Scene2D { return overlayScene(384.0, 28.0, true); }

function uiProfilerOverlayMinimal(): Scene2D { return overlayScene(256.0, 16.0, false); }

function designFoldLabels(s: Scene2D): Scene2D {
	const ink: Color = rgba(0.86, 0.90, 0.98, 1.0);
	s.add(s.label("design labels stay crisp when folded", 9.0, ink).at(6.0, 8.0));
	s.add(s.label("LetterBox scale one point six", 13.0, ink).at(6.0, 30.0));
	s.add(s.label("0123456789 iiiimmmm WAVE", 11.0, ink).at(6.5, 60.0));
	return s;
}

function textDesignFold(): Scene2D {
	const s = Scene2D.create(DARK);
	s.setScaleMode(ScaleMode.LetterBox, 200.0, 125.0);
	return designFoldLabels(s);
}

function textDesignFoldDpi(): Scene2D { return designFoldLabels(Scene2D.create(DARK)); }

function filterManyTargets(): Scene2D {
	const s = Scene2D.create(DARK);
	for (let k: int32 = 0; k < MANY_TARGETS_COUNT; k++) {
		const column: float32 = (k % MANY_TARGETS_COLUMNS) as float32;
		const row: float32 = (k / MANY_TARGETS_COLUMNS) as float32;
		const x: float32 = MANY_TARGETS_ORIGIN + column * MANY_TARGETS_STEP;
		const y: float32 = MANY_TARGETS_ORIGIN + row * MANY_TARGETS_STEP;
		const group = s.rect(0.0, 0.0, rgba(0.0, 0.0, 0.0, 0.0)).at(x, y);
		group.setAlpha(0.5);
		group.setFilter(blurFilter(0.0));
		group.addChild(s.rect(24.0, 18.0, rgba(0.95, 0.35, 0.30, 1.0)));
		group.addChild(s.rect(24.0, 18.0, rgba(0.30, 0.75, 0.95, 1.0)).at(10.0, 8.0));
		s.add(group);
	}
	return s;
}

// ===== regress/ — one row per "Known defects" entry that has pixels =====

// Twenty-two sizes of a 62-glyph line. Under fontstash they overflowed its 512² atlas (the
// table row says what that cost); the glyph layer's paged atlas has to place all of them.
function regressAtlasFull(): Scene2D {
	const s = Scene2D.create(DARK);
	for (let i: int32 = 0; i < 22; i++) {
		const size: float32 = 9.0 + (i as float32) * 2.0;
		s.add(s.label(
			"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789",
			size,
			LIGHT,
		).at(4.0, (i as float32) * 11.0));
	}
	return s;
}

// Every Label and Graphics owns an sg_buffer and sokol's default pool holds 128, so past
// about 126 of them the rest silently do not draw. P1 replaces them with one growing buffer.
function regressNodeCap(): Scene2D {
	const s = Scene2D.create(DARK);
	for (let i: int32 = 0; i < 200; i++) {
		const column: float32 = ((i % 20) as float32) * 26.0 + 4.0;
		const row: float32 = ((i / 20) as float32) * 16.0 + 4.0;
		s.add(s.label(String(i), 11.0, LIGHT).at(column, row));
	}
	return s;
}

// render.ms:216-283 opens the filter's render-target pass inside the swapchain pass, and
// begin2d resets the batch state, so the vertices pending when the filter is reached are
// dropped and the siblings after it draw with the filter's leftover state. The red bar is
// emitted before the filtered node and the blue one after it.
function regressFilterNestedPass(): Scene2D {
	const s = Scene2D.create(DARK);
	s.add(s.rect(220.0, 22.0, rgba(0.95, 0.35, 0.30, 1.0)).at(18.0, 14.0));
	const host = filterHost(s, 60.0, 46.0);
	host.setFilter(blurFilter(5.0));
	s.add(host);
	s.add(s.rect(220.0, 22.0, rgba(0.30, 0.75, 0.95, 1.0)).at(18.0, 122.0));
	return s;
}

// scene.ms:89 passes the logical size to begin2d as `wf as int32`, so at DPI 1.5 a 256-pixel
// framebuffer becomes 170 logical pixels instead of 170.666 and the NDC mapping carries the
// fraction as an error that grows with x. The right column sits against the truncated edge.
function regressDpiTruncation(): Scene2D {
	const s = Scene2D.create(DARK);
	for (let i: int32 = 0; i < 9; i++) {
		const y: float32 = 6.0 + (i as float32) * 11.0;
		s.add(s.rect(6.0, 8.0, rgba(0.95, 0.80, 0.45, 1.0)).at(164.0, y));
		s.add(s.rect(6.0, 8.0, LIGHT).at(2.0, y));
	}
	s.add(s.rect(170.0, 2.0, rgba(0.35, 0.85, 0.50, 1.0)).at(0.0, 104.0));
	return s;
}

// batcher.c:141-148 hard-wires both samplers to SG_WRAP_REPEAT, so a tile that reaches the
// edge of its texture blends in the opposite edge instead of clamping. P1's own commit,
// because it changes edge pixels everywhere.
function regressSamplerRepeat(): Scene2D {
	const s = Scene2D.create(DARK);
	const t = sheet();
	const rightEdge = s.sprite(t.sub(t.texW - 6.0, 0.0, 6.0, t.texH)).at(20.0, 16.0);
	rightEdge.setSize(60.0, 120.0);
	const topEdge = s.sprite(t.sub(0.0, 0.0, t.texW, 6.0)).at(100.0, 16.0);
	topEdge.setSize(130.0, 60.0);
	s.add(rightEdge);
	s.add(topEdge);
	return s;
}

// draw.ms:20 caps the frame at 65536 vertices and batcher.c:90 sizes the GPU buffer to the
// same, but sg_append_buffer accumulates across flushes within a frame, so once the frame's
// total passes the cap sokol drops the appends and the rest of the scene disappears.
// 12000 quads is 72000 vertices.
function regressVertexCap(): Scene2D {
	const s = Scene2D.create(DARK);
	for (let i: int32 = 0; i < 12000; i++) {
		const column: float32 = ((i % 120) as float32) * 2.0;
		const row: float32 = ((i / 120) as float32) * 1.6;
		const swatch: Color = i % 3 == 0 ? rgba(0.95, 0.40, 0.35, 1.0) : rgba(0.35, 0.85, 0.50, 1.0);
		s.add(s.rect(1.6, 1.2, swatch).at(column, row));
	}
	return s;
}

// ===== the builder list, in tests/golden/table.ms order =====

// The demo rows drive src/examples/renderer2d.ms through its own init/step/present and never
// call a builder; this stands in for their slot so the two lists stay the same length.
function demoPlaceholder(): Scene2D { return Scene2D.create(DARK); }

// Paired with the row name, not just positional. A length check cannot catch a builder
// inserted at the wrong index — and the failure that follows is the worst kind: a correct
// image written under the wrong name, which `--update` would then commit as the golden.
export interface SceneBuilder {
	name: string;
	build: () => Scene2D;
}
export function sceneBuilders(): SceneBuilder[] {
	return [
		{ name: "harness/solid", build: harnessSolid },
		{ name: "harness/mustFail", build: harnessSolid },

		{ name: "prim/roundedRect", build: primRoundedRect },
		{ name: "prim/strokeRect", build: primStrokeRect },
		{ name: "prim/ellipsePieRing", build: primEllipsePieRing },
		{ name: "prim/polygonBezier", build: primPolygonBezier },
		{ name: "prim/gradientLinear", build: primGradientLinear },
		{ name: "prim/gradientRadial", build: primGradientRadial },
		{ name: "prim/gradientOklab", build: primGradientOklab },
		{ name: "prim/gradientMultiStop", build: primGradientMultiStop },
		{ name: "prim/ditherBand", build: primDitherBand },
		{ name: "prim/patterns", build: primPatterns },
		{ name: "prim/textModes", build: primTextModes },

		{ name: "prim/aaRotatedBox", build: primAaRotatedBox },
		{ name: "prim/aaGraphics", build: primAaGraphics },
		{ name: "prim/aaNonUniformBox", build: primAaNonUniformBox },
		{ name: "prim/subpixelFill", build: primSubpixelFill },
		{ name: "prim/perCornerRadii", build: primPerCornerRadii },
		{ name: "prim/perSideBorders", build: primPerSideBorders },
		{ name: "prim/dashedBorder", build: primDashedBorder },
		{ name: "prim/cardWithLabel", build: primCardWithLabel },
		{ name: "prim/dropShadow", build: primDropShadow },
		{ name: "prim/insetShadow", build: primInsetShadow },
		{ name: "prim/aaShadow", build: primAaShadow },
		{ name: "prim/cardOneInstance", build: primCardOneInstance },
		{ name: "prim/boxFills", build: primBoxFills },
		{ name: "prim/shadowStack", build: primShadowStack },

		{ name: "xform/rotate", build: xformRotate },
		{ name: "xform/scale", build: xformScale },
		{ name: "xform/pivot", build: xformPivot },
		{ name: "xform/tilePivot", build: xformTilePivot },
		{ name: "xform/nonUniform", build: xformNonUniform },

		{ name: "snap/hairlineDpi100", build: snapHairlines },
		{ name: "snap/hairlineDpi125", build: snapHairlines },
		{ name: "snap/hairlineDpi150", build: snapHairlines },
		{ name: "snap/fractionalSplit", build: snapFractionalSplit },
		{ name: "snap/fractionalOrigin", build: snapFractionalOrigin },
		{ name: "snap/zeroBorder", build: snapZeroBorder },

		{ name: "clip/nestedMasks", build: clipNestedMasks },
		{ name: "clip/rotatedMask", build: clipRotatedMask },
		{ name: "clip/scrolledList", build: clipScrolledList },

		{ name: "text/code13Dpi100", build: textCode },
		{ name: "text/code13Dpi125", build: textCode },
		{ name: "text/code13Dpi150", build: textCode },
		{ name: "text/wrapped", build: textWrapped },
		{ name: "text/multilineAlign", build: textMultilineAlign },
		{ name: "text/cjkFallback", build: textCjkFallback },
		{ name: "text/fontStyles", build: textFontStyles },
		{ name: "text/filteredDpi125", build: textFilteredDpi125 },
		{ name: "text/decorations", build: textDecorations },
		{ name: "text/underlineStyles", build: textUnderlineStyles },
		{ name: "text/caretSelection", build: textCaretSelection },
		{ name: "text/ligature", build: textLigature },
		{ name: "text/colourEmoji", build: textColourEmoji },
		{ name: "text/spriteGlyphsDpi100", build: textSpriteGlyphsDpi100 },
		{ name: "text/spriteGlyphs", build: textSpriteGlyphs },
		{ name: "text/spriteGlyphsDpi150", build: textSpriteGlyphsDpi150 },

		{ name: "image/nearestLinear", build: imageNearestLinear },
		{ name: "image/tileWrap", build: imageTileWrap },
		{ name: "image/sceneSmooth", build: imageSceneSmooth },
		{ name: "image/subFlip", build: imageSubFlip },
		{ name: "image/colorPipeline", build: imageColorPipeline },
		{ name: "image/objectFit", build: imageObjectFit },
		{ name: "image/cornerRadii", build: imageCornerRadii },
		{ name: "image/grayscale", build: imageGrayscale },
		{ name: "image/scaleGrid", build: imageScaleGrid },
		{ name: "image/tileGroup", build: imageTileGroup },
		{ name: "image/animatedFrames", build: imageAnimatedFrames },

		{ name: "filter/blur", build: filterBlur },
		{ name: "filter/glow", build: filterGlow },
		{ name: "filter/dropShadow", build: filterDropShadow },
		{ name: "filter/afterTintedSibling", build: filterAfterTintedSibling },
		{ name: "filter/maskAtDpi150", build: filterMaskAtDpi },
		{ name: "filter/dropShadowAlpha", build: filterDropShadowAlpha },
		{ name: "filter/groupOpacity", build: filterGroupOpacity },

		{ name: "regress/atlasFull", build: regressAtlasFull },
		{ name: "regress/nodeCap", build: regressNodeCap },
		{ name: "regress/dpiTruncation", build: regressDpiTruncation },
		{ name: "regress/samplerRepeat", build: regressSamplerRepeat },
		{ name: "regress/vertexCap", build: regressVertexCap },
		{ name: "regress/filterNestedPass", build: regressFilterNestedPass },

		{ name: "demo/frame001", build: demoPlaceholder },
		{ name: "demo/frame030", build: demoPlaceholder },
		{ name: "demo/frame090", build: demoPlaceholder },
		{ name: "demo/frame200", build: demoPlaceholder },
		{ name: "clip/maskScroll", build: clipMaskScroll },
		{ name: "clip/cameraPan", build: clipCameraPan },
		{ name: "order/noOverlapLanes", build: orderNoOverlapLanes },
		{ name: "mixed/void3dTarget", build: mixedVoid3dTarget },
		{ name: "mixed/void3dTranslucentTarget", build: mixedVoid3dTranslucentTarget },
		{ name: "image/premultipliedEffect", build: imagePremultipliedEffect },
		{ name: "image/premultipliedStyle", build: imagePremultipliedStyle },
		{ name: "filter/manyTargets", build: filterManyTargets },
		{ name: "prim/effectOnUi", build: primEffectOnUi },
		{ name: "text/sdfRotated", build: textSdfRotated },
		{ name: "text/sdfZoom4", build: textSdfZoom4 },
		{ name: "text/sdfScaleDown", build: textSdfScaleDown },
		{ name: "text/sdfColorEffect", build: textSdfColorEffect },
		{ name: "icon/tinted", build: iconTinted },
		{ name: "icon/tintedDpi150", build: iconTinted },
		{ name: "ui/profilerOverlayFull", build: uiProfilerOverlayFull },
		{ name: "ui/profilerOverlayMinimal", build: uiProfilerOverlayMinimal },
		{ name: "text/designFold", build: textDesignFold },
		{ name: "text/designFoldDpi", build: textDesignFoldDpi },
		{ name: "text/bidiHebrew", build: textBidiHebrew },
		{ name: "text/bidiHebrewWrap", build: textBidiHebrewWrap },
		{ name: "text/bidiMixedLatinHebrew", build: textBidiMixedLatinHebrew },
		{ name: "text/bidiArabic", build: textBidiArabic },
		{ name: "text/bidiArabicMixed", build: textBidiArabicMixed },
		{ name: "text/bidiSelection", build: textBidiSelection },
		{ name: "text/bidiDecorations", build: textBidiDecorations },
		{ name: "text/outline", build: textOutline },
		{ name: "text/outlineDpi125", build: textOutline },
		{ name: "text/outlineTight", build: textOutlineTight },
		{ name: "text/outlineAlpha", build: textOutlineAlpha },
		{ name: "text/outlineRuns", build: textOutlineRuns },
		{ name: "text/outlineColorEffect", build: textOutlineColorEffect },
		{ name: "text/outlineSdfRotated", build: textOutlineSdfRotated },
		{ name: "text/outlineSdfZoom4", build: textOutlineSdfZoom4 },
		{ name: "text/outlineSdfScaleDown", build: textOutlineSdfScaleDown },
		{ name: "text/outlineSdfSeam", build: textOutlineSdfSeam },
		{ name: "clip/roundedMask", build: clipRoundedMask },
		{ name: "filter/mask", build: filterMask },
		{ name: "shader/drawable", build: shaderDrawable },
		{ name: "shader/filter", build: shaderFilterScene },
		{ name: "prim/perspectiveCard", build: primPerspectiveCard },
		{ name: "prim/pictureGradient", build: primPictureGradient },
		{ name: "views/minimapHud", build: viewsMinimapHud },
		{ name: "shader/filterOffsets", build: shaderFilterOffsetsScene },
		{ name: "shader/texture", build: shaderTextureScene },
		{ name: "image/scaleGridRepeat", build: imageScaleGridRepeat },
		{ name: "shader/filterReach", build: shaderFilterReachScene },
		{ name: "order/openingFill", build: orderOpeningFill },
		{ name: "text/runSizes", build: textRunSizes },
		{ name: "prim/outlines", build: primOutlines },
	];
}
