// Void — 2D demo (functional h2d-style). Build a scene with factories + extension
// methods (rect/sprite/label, .at, .addChild), then s.present() each frame (owns the pass).
// Reads like Heaps h2d, runs functional. Native + WebGPU + WebGL2.

import { Texture } from "../gpu/texture";
import { KeyCode } from "../platform/appEvent";
import {
	gfxSetup, makeImage, makeView, keyDown, fbWidth, fbHeight,
} from "../host/gpu";
import { RenderTarget } from "../gpu/target";
import { PixelFormat } from "../gpu/door";
import {
	setup2d, preparePipelines, begin2d, flushTargets, beginTarget, endTarget, drawRect, drawImage,
} from "../void2d/draw";
import { blurToTarget, drawGlow, drawDropShadow } from "../void2d/filter";
import { NodeRef, Scene2D } from "../void2d/node";
import {
	fillRoundedRect, strokeRect, fillEllipse, fillPie, fillRing, fillPolygon, fillTexPolygon,
	strokePoly, cubicBezier, fillGradientRect, fillRadialGradient,
} from "../void2d/graphics";
import { colorMatrixGrayscale } from "../void2d/effect";
import { Align } from "../void2d/textLayout";
import { add, present, tick } from "../void2d/scene";
import {
	Color, Tile, Vec2, rgba, tile, sub, flipX, vec2, Smooth, targetTile,
} from "../void2d/types";
import { BlendMode } from "../gpu/state";
import { loadImageFile } from "../assets/imageFile";

const SCENE_WIDTH: float32 = 980.0;
const SCENE_HEIGHT: float32 = 720.0;
const PAN_SPEED: float32 = 5.0;
const FILTER_SIZE: float32 = 256.0;
const TRANSPARENT: Color = rgba(0.0, 0.0, 0.0, 0.0);
const WHITE: Color = rgba(1.0, 1.0, 1.0, 1.0);

// The parts the frames move.
interface Demo {
	scene: Scene2D;
	panel: NodeRef;
	logo: NodeRef;
	green: NodeRef;
}

struct Picture {
	texture: Texture;
	// The whole of it, at its own size.
	sheet: Tile;
}

let demo: Demo | null = null;
let slide: float32 = 0.0;
let direction: float32 = 1.0;
// The camera is recomputed from the surface size on every draw, so a pan cannot live in
// cam.x/y — the fit would overwrite it. It accumulates here and the fit adds it.
let panX: float32 = 0.0;
let panY: float32 = 0.0;
const sharp = RenderTarget.unallocated(PixelFormat.Rgba8, true);
const blurred = RenderTarget.unallocated(PixelFormat.Rgba8, true);
const glow = RenderTarget.unallocated(PixelFormat.Rgba8, true);
const shadow = RenderTarget.unallocated(PixelFormat.Rgba8, true);

export function init2d(): void {
	gfxSetup();
	setup2d();
	const prepared: Vec<BlendMode> = [BlendMode.Alpha, BlendMode.Add, BlendMode.None];
	preparePipelines(prepared);
	const s = Scene2D.create(rgba(0.08, 0.09, 0.12, 1.0));
	const picture = loadPicture("assets/test.png");
	demo = addPanel(s, picture);
	addShapes(s);
	addGradients(s);
	addClipped(s);
	addTiles(s, picture);
	addText(s);
	addTexturedArrow(s, picture.sheet);
	addFilters(s);
}

function loadPicture(path: string): Picture {
	const image = loadImageFile(path);
	const handle =
		makeImage(image.pixels as Readonly<Span<uint32>>, image.width, image.height);
	const texture = Texture.adopt(handle, makeView(handle), image.width, image.height);
	return { texture, sheet: tile(texture, image.width as float32, image.height as float32) };
}

function addPanel(s: Scene2D, picture: Picture): Demo {
	const sheet = picture.sheet;
	const halfWidth = sheet.w * 0.5;
	const halfHeight = sheet.h * 0.5;
	const logoHeight: float32 = 180.0;
	const logoTile = tile(picture.texture, logoHeight * sheet.w / sheet.h, logoHeight);
	const logo = s.sprite(logoTile).at(30.0, 200.0);

	const crop = s.sprite(sheet.sub(0.0, 0.0, halfWidth, halfHeight)).at(210.0, 30.0);
	crop.setSize(120.0, 120.0).setColorAdd(rgba(0.35, 0.0, 0.0, 0.0));

	const green = s.rect(140.0, 140.0, rgba(0.35, 0.80, 0.45, 1.0)).at(180.0, 180.0);
	green.setAlpha(0.6).setBlend(BlendMode.Add).setPivot(70.0, 70.0).setZIndex(10);

	const frames: Tile[] = [
		sheet.sub(0.0, 0.0, halfWidth, halfHeight),
		sheet.sub(halfWidth, 0.0, halfWidth, halfHeight),
		sheet.sub(halfWidth, halfHeight, halfWidth, halfHeight),
		sheet.sub(0.0, halfHeight, halfWidth, halfHeight),
	];
	const animated = s.anim(frames, 6.0).at(250.0, 250.0);
	animated.setSize(90.0, 90.0);

	const panel = s.rect(360.0, 380.0, rgba(0.16, 0.18, 0.24, 1.0)).at(60.0, 60.0);
	const grey = s.rect(160.0, 70.0, rgba(0.90, 0.30, 0.35, 1.0)).at(30.0, 30.0);
	grey.setColorMatrix(colorMatrixGrayscale(1.0));
	for (const part of [grey, crop, green, logo, animated]) { panel.addChild(part); }
	panel.addChild(s.label("hello void2d", 40.0, rgba(0.95, 0.96, 1.0, 1.0)).at(20.0, 400.0));
	s.add(panel);
	return { scene: s, panel, logo, green };
}

function addShapes(s: Scene2D): void {
	const shapes = s.graphics().at(460.0, 40.0);
	shapes.fillRoundedRect(0.0, 0.0, 170.0, 90.0, 22.0, rgba(0.30, 0.55, 0.85, 1.0));
	shapes.strokeRect(0.0, 0.0, 170.0, 90.0, 4.0, rgba(0.85, 0.92, 1.0, 1.0));
	shapes.fillEllipse(45.0, 165.0, 45.0, 28.0, rgba(0.95, 0.75, 0.25, 1.0));
	shapes.fillPie(150.0, 165.0, 45.0, 0.0, 4.2, rgba(0.85, 0.40, 0.55, 1.0));
	shapes.fillRing(255.0, 165.0, 45.0, 26.0, -1.2, 4.5, rgba(0.45, 0.80, 0.55, 1.0));
	const curve = cubicBezier(
		vec2(0.0, 250.0), vec2(80.0, 200.0), vec2(180.0, 320.0), vec2(280.0, 250.0), 40,
	);
	shapes.strokePoly(curve, 6.0, rgba(0.40, 0.75, 1.0, 1.0), false);
	const arrow: Vec2[] = [
		vec2(300.0, 60.0), vec2(345.0, 60.0), vec2(345.0, 35.0), vec2(390.0, 80.0),
		vec2(345.0, 125.0), vec2(345.0, 100.0), vec2(300.0, 100.0),
	];
	shapes.fillPolygon(arrow, rgba(0.62, 0.50, 0.92, 1.0));
	s.add(shapes);
}

function addGradients(s: Scene2D): void {
	const quarterTurn: float32 = 1.5708;
	const gradients = s.graphics().at(40.0, 452.0);
	gradients.fillGradientRect(
		0.0, 0.0, 150.0, 95.0, rgba(0.20, 0.45, 0.95, 1.0), rgba(0.95, 0.30, 0.55, 1.0), 0.0,
	);
	gradients.fillGradientRect(
		170.0, 0.0, 150.0, 95.0, rgba(0.15, 0.75, 0.55, 1.0), rgba(0.98, 0.85, 0.25, 1.0),
		quarterTurn,
	);
	gradients.fillRadialGradient(385.0, 47.0, 42.0, WHITE, rgba(0.30, 0.15, 0.60, 1.0));
	s.add(gradients);
}

function addClipped(s: Scene2D): void {
	const mask = s.mask(150.0, 120.0).at(470.0, 380.0);
	mask.addChild(s.rect(240.0, 240.0, rgba(0.92, 0.52, 0.20, 1.0)).at(-40.0, -40.0));
	mask.addChild(s.label("clipped", 40.0, rgba(0.1, 0.1, 0.14, 1.0)).at(8.0, 50.0));
	s.add(mask);
}

function addTiles(s: Scene2D, picture: Picture): void {
	const sheet = picture.sheet;
	const grid = s.scaleGrid(sheet, 36.0, 36.0, 36.0, 36.0).at(650.0, 380.0);
	s.add(grid.setSize(270.0, 150.0));

	s.add(s.rect(120.0, 120.0, rgba(0.20, 0.85, 0.85, 1.0)).at(470.0, 530.0));
	const keyed = s.sprite(tile(picture.texture, 120.0, 120.0)).at(470.0, 530.0);
	s.add(keyed.setColorKey(rgba(0.05, 0.05, 0.07, 1.0)));

	s.add(s.sprite(tile(picture.texture, 90.0, 90.0).flipX()).at(610.0, 545.0));

	const texels = sheet.sub(sheet.w * 0.40, sheet.h * 0.38, 14.0, 14.0);
	s.add(s.sprite(texels).at(720.0, 555.0).setSize(80.0, 80.0).setSmooth(Smooth.Off));
	s.add(s.sprite(texels).at(810.0, 555.0).setSize(80.0, 80.0));
}

function addText(s: Scene2D): void {
	const centred = s.label("Void 2D\ncentered\nmulti-line", 34.0, rgba(0.92, 0.96, 1.0, 1.0));
	s.add(centred.at(800.0, 285.0).setTextAlign(Align.Center));

	const wrapped = s.label(
		"The quick brown fox jumps over the lazy void dog.", 26.0, rgba(0.82, 0.88, 1.0, 1.0),
	);
	s.add(wrapped.at(40.0, 565.0).setMaxWidth(330.0).setLineSpacing(5.0).setLetterSpacing(1.0));
}

function addTexturedArrow(s: Scene2D, sheet: Tile): void {
	const textured = s.graphics().at(815.0, 170.0);
	const arrow: Vec2[] = [
		vec2(0.0, 32.0), vec2(48.0, 32.0), vec2(48.0, 6.0), vec2(95.0, 52.0),
		vec2(48.0, 98.0), vec2(48.0, 72.0), vec2(0.0, 72.0),
	];
	textured.fillTexPolygon(sheet, arrow, 0.0, 0.0, 100.0, 100.0, WHITE);
	s.add(textured);
}

function addFilters(s: Scene2D): void {
	const side = FILTER_SIZE as int32;
	for (const target of [sharp, blurred, glow, shadow]) { target.resize(side, side); }
	s.add(s.sprite(targetTile(glow, 120.0, 120.0).premultiplied()).at(700.0, 262.0));
	s.add(s.sprite(targetTile(shadow, 120.0, 120.0).premultiplied()).at(828.0, 262.0));
}

// A frame is one step of the animation and then one draw of it. They are separate because
// the golden runner draws the same state twice and requires the two captures to be
// identical before either is compared to a golden (docs/TESTING.md, "Distrust the harness
// before the engine"); with them fused there is no way to redraw without moving.
export function frame2d(): void {
	step2d((1.0 / 60.0) as float32);
	present2d();
}

export function step2d(dt: float32): void {
	const own = demo;
	if (own === null) { return; }

	slide += direction * 1.6;
	if (slide > 140.0) { direction = -1.0; }
	if (slide < 0.0) { direction = 1.0; }
	own.logo.setX(30.0 + slide);
	own.panel.setScale(0.85 + slide / 466.0);
	own.green.setRotation(own.green.local().rotation + 0.03);

	if (keyDown(KeyCode.D as int32)) { panX += PAN_SPEED; }
	if (keyDown(KeyCode.A as int32)) { panX -= PAN_SPEED; }
	if (keyDown(KeyCode.S as int32)) { panY += PAN_SPEED; }
	if (keyDown(KeyCode.W as int32)) { panY -= PAN_SPEED; }

	own.scene.tick(dt);
}

export function present2d(): void {
	const own = demo;
	if (own === null) { return; }
	fitCamera(own.scene);
	drawFilters();
	own.scene.present();
}

// Auto-fit the ~980x720 scene into whatever surface hosts it (embed views are
// smaller / different aspect than the 800x600 desktop window). Centered, zoom to fit.
function fitCamera(s: Scene2D): void {
	const across = (fbWidth() as float32) / SCENE_WIDTH;
	const down = (fbHeight() as float32) / SCENE_HEIGHT;
	s.cam.zoom = Math.min(across, down);
	s.cam.x = 480.0 + panX;
	s.cam.y = 350.0 + panY;
	s.cam.anchorX = 0.5;
	s.cam.anchorY = 0.5;
}

// F3 filters: render a bold gold plus once into `sharp`, blur it (preserving `sharp`), then
// composite a glow (additive halo) and a drop shadow (offset, behind) - each with the sharp
// original drawn on top. The blurred silhouette is reused by both tiles.
//
// Since P1 none of this opens a pass. `begin2d` starts a display list, each `beginTarget`
// brackets a region of it, and `flushTargets` replays every one of those regions as its own
// pass with nothing else open. The swapchain list stays empty here - the visible frame is
// the scene's own `present()`, which starts its own list.
function drawFilters(): void {
	const plus = rgba(1.0, 0.82, 0.35, 1.0);
	begin2d(FILTER_SIZE, FILTER_SIZE, 1.0);
	openFilter(sharp, TRANSPARENT);
	drawRect(vec2(108.0, 40.0), vec2(40.0, 176.0), plus, BlendMode.Alpha);
	drawRect(vec2(40.0, 108.0), vec2(176.0, 40.0), plus, BlendMode.Alpha);
	endTarget();

	// 16, not 5: the old kernel turned a radius of 5 into a 16-texel spread, and the look the
	// demo was tuned for is the one the corrected kernel reaches by being asked for it.
	blurToTarget(sharp, blurred, 16.0, FILTER_SIZE);

	openFilter(glow, rgba(0.06, 0.07, 0.10, 1.0));
	drawGlow(blurred, 0.0, 0.0, FILTER_SIZE, FILTER_SIZE, rgba(1.0, 0.70, 0.25, 1.0), 1.8);
	drawSharp();
	endTarget();

	openFilter(shadow, rgba(0.88, 0.90, 0.94, 1.0));
	drawDropShadow(
		blurred, 12.0, 14.0, FILTER_SIZE, FILTER_SIZE, rgba(0.08, 0.08, 0.14, 1.0), 1.0,
	);
	drawSharp();
	endTarget();
	flushTargets();
}

function openFilter(target: RenderTarget, clear: Color): void {
	beginTarget(target, FILTER_SIZE, FILTER_SIZE, 1.0, 0.0, 0.0, clear);
}

function drawSharp(): void {
	const original = targetTile(sharp, FILTER_SIZE, FILTER_SIZE).premultiplied();
	drawImage(original, vec2(0.0, 0.0), vec2(FILTER_SIZE, FILTER_SIZE), WHITE, BlendMode.Alpha);
}
