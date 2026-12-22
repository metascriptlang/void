import {
	AtlasError,
	GlyphAtlas,
	GlyphKey,
	GlyphTile,
	NO_GLYPH_PAGE,
	NO_GLYPH_PAGE_HANDLE,
	PageKind,
	maskKey,
} from "../void2d/glyphAtlas";
import {
	IconId,
	ICON_SUPERSAMPLE,
	acquireIconMask,
	allocateIconPlacement,
	iconRasterizations,
	iconHeight,
	iconTile,
	iconWidth,
	maskSide,
	placeIcon,
	registerIcon,
	releaseIconPlacement,
} from "../void2d/icon";
import { PICTURE_SETTLED_FRAMES } from "../void2d/pictureMask";
import { beginGlyphFrame, glyphAtlas } from "../void2d/labelText";
import { Scene2D } from "../void2d/node";
import { add, addView, close, isDirty, paint, setViewport } from "../void2d/scene";
import { frameEnd } from "../void2d/draw";
import { identity2d, rgba, trs2d } from "../void2d/types";
import { approx } from "./helpers";
import { SvgMaskError } from "../void2d/svgMask";
import { void2dGlyphPageTexel } from "../void2d/glyph";
import { loadFace, glyphIndex } from "../void2d/face";

const SQUARE: string = `<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" ` +
	`viewBox="0 0 24 24"><rect x="0" y="0" width="24" height="24" fill="#000"/></svg>`;
const DOT: string = `<svg xmlns="http://www.w3.org/2000/svg" width="12" height="12" ` +
	`viewBox="0 0 12 12"><circle cx="6" cy="6" r="4" fill="#000"/></svg>`;

function registered(svg: string): IconId {
	const r = registerIcon(svg);
	if (!r.ok) {
		console.log(`test icon refused: ${r.error.what}`);
		unreachable;
	}
	return r.value;
}

function texelAt(atlas: GlyphAtlas, t: GlyphTile, dx: int32, dy: int32): int32 {
	return void2dGlyphPageTexel(atlas.pageHandle(t.page) as int32, t.x + dx, t.y + dy);
}

test "registering an icon answers its natural size and each registration is its own id" {
	const a: IconId = registered(SQUARE);
	const b: IconId = registered(DOT);
	assert a != b;
	assert iconWidth(a) == 24.0 && iconHeight(a) == 24.0;
	assert iconWidth(b) == 12.0 && iconHeight(b) == 12.0;
}

test "an unparsable icon and one using an element the module refuses are named, not drawn" {
	const bad = registerIcon("not an svg");
	assert !bad.ok;
	if (!bad.ok) { assert bad.error.error == SvgMaskError.Unparsable; }
	const used = registerIcon(
		`<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8" viewBox="0 0 8 8">` +
		`<defs><rect id="r" width="4" height="4"/></defs><use href="#r"/></svg>`,
	);
	assert !used.ok;
	if (!used.ok) {
		assert used.error.error == SvgMaskError.Unsupported;
	}
}

test "the mask side is twice the device pixels rounded up and nothing for no size" {
	assert ICON_SUPERSAMPLE == 2;
	assert maskSide(24.0) == 48;
	assert maskSide(16.0 * 1.5) == 48;
	assert maskSide(24.2) == 50;
	assert maskSide(24.0005) == 48;
	assert maskSide(24.002) == 50;
	assert maskSide(0.5) == 2;
	assert maskSide(0.0) == 0;
	assert maskSide(-3.0) == 0;
	assert maskSide(1.0e9) > 0;
	assert maskSide(3.0e38) == maskSide(1.0e9);
}

test "the same icon at the same mask size is one tile and the second costs no rasterization" {
	const atlas = GlyphAtlas.create(128, 4);
	defer atlas.dispose();
	const id: IconId = registered(SQUARE);
	const first = acquireIconMask(atlas, id, 48, 48);
	assert first.ok;
	assert atlas.rasterizations == 1;
	const second = acquireIconMask(atlas, id, 48, 48);
	assert second.ok;
	assert atlas.rasterizations == 1;
	if (first.ok && second.ok) {
		assert first.value == second.value;
		assert atlas.tile(first.value).refs == 2;
		assert atlas.tile(first.value).page != NO_GLYPH_PAGE;
	}
}

test "two sizes of one icon and two icons at one size are separate tiles" {
	const atlas = GlyphAtlas.create(128, 4);
	defer atlas.dispose();
	const square: IconId = registered(SQUARE);
	const dot: IconId = registered(DOT);
	const small = acquireIconMask(atlas, square, 32, 32);
	const large = acquireIconMask(atlas, square, 48, 48);
	const other = acquireIconMask(atlas, dot, 32, 32);
	assert small.ok && large.ok && other.ok;
	if (small.ok && large.ok && other.ok) {
		assert small.value != large.value;
		assert small.value != other.value;
		assert atlas.tile(large.value).width == 48;
	}
	assert atlas.rasterizations == 3;
}

// A label glyph and an icon on one page bind one view, so they share a draw.
test "an icon's mask lands on the coverage page its label's glyphs use" {
	const face: int32 = try loadFace("assets/font.ttf") catch -1;
	assert face >= 0;
	const atlas = GlyphAtlas.create(256, 4);
	defer atlas.dispose();
	const glyph = atlas.acquire({
		kind: PageKind.Coverage, face: face, glyph: glyphIndex(face, "g".code), sizePx: 13.0,
		variant: 0, outline: 0,
	});
	const icon = acquireIconMask(atlas, registered(DOT), 32, 32);
	assert glyph.ok && icon.ok;
	if (!glyph.ok || !icon.ok) { return; }
	assert atlas.tile(icon.value).page == atlas.tile(glyph.value).page;
	assert atlas.pageCount() == 1;
}

test "a mask tile holds the rasterized alpha and its gutter stays zero" {
	const atlas = GlyphAtlas.create(128, 4);
	defer atlas.dispose();
	const id: IconId = registered(SQUARE);
	const r = acquireIconMask(atlas, id, 40, 40);
	assert r.ok;
	if (!r.ok) { return; }
	const t = atlas.tile(r.value);
	assert t.width == 40 && t.height == 40 && t.left == 0 && t.top == 0;
	assert atlas.pageKind(t.page) == PageKind.Coverage;
	assert texelAt(atlas, t, 0, 0) == 255;
	assert texelAt(atlas, t, 39, 39) == 255;
	assert texelAt(atlas, t, 20, 20) == 255;
	assert texelAt(atlas, t, 40, 0) == 0;
	assert texelAt(atlas, t, 0, 40) == 0;
	assert texelAt(atlas, t, 40, 40) == 0;
}

test "a mask tile sits on an R8 coverage page that text then reuses" {
	const atlas = GlyphAtlas.create(64, 4);
	defer atlas.dispose();
	const id: IconId = registered(SQUARE);
	assert acquireIconMask(atlas, id, 32, 32).ok;
	assert atlas.pageCount() == 1;
	assert atlas.residentBytes() == 64 * 64;
	assert atlas.ensurePage() != NO_GLYPH_PAGE_HANDLE;
	assert atlas.pageCount() == 1;
	assert atlas.residentBytes() == 64 * 64;
}

test "released masks are reclaimed whole when the page is full and nothing holds them" {
	const atlas = GlyphAtlas.create(64, 1);
	defer atlas.dispose();
	const square: IconId = registered(SQUARE);
	const dot: IconId = registered(DOT);
	const first = acquireIconMask(atlas, square, 48, 48);
	assert first.ok;
	const drawnBefore: int32 = iconRasterizations();
	const blocked = acquireIconMask(atlas, dot, 40, 40);
	assert !blocked.ok;
	assert iconRasterizations() == drawnBefore;
	assert atlas.reclaims == 0;
	assert atlas.rasterizations == 1;
	if (first.ok) { atlas.release(first.value); }
	const after = acquireIconMask(atlas, dot, 40, 40);
	assert after.ok;
	assert atlas.reclaims == 1;
	assert !atlas.cached(maskKey(square as int32, 48, 48));
}

test "a mask larger than a page is refused by name before it is rasterized" {
	const atlas = GlyphAtlas.create(64, 4);
	defer atlas.dispose();
	const id: IconId = registered(SQUARE);
	const r = acquireIconMask(atlas, id, 64, 32);
	assert !r.ok;
	if (!r.ok) { assert r.error == "TooLarge: a 64x32 mask does not fit a 64 page"; }
	assert atlas.rasterizations == 0;
	assert atlas.pageCount() == 0;
}

test "mask keys differ by icon, width and height and never collide with another kind" {
	const a = maskKey(3, 48, 48);
	assert a.packed() != maskKey(4, 48, 48).packed();
	assert a.packed() != maskKey(3, 50, 48).packed();
	assert a.packed() != maskKey(3, 48, 50).packed();
	const coverage: GlyphKey = { ...a, kind: PageKind.Coverage };
	assert a.packed() != coverage.packed();
	assert maskKey(65534, 8192, 8192).packed() != maskKey(65534, 8192, 8191).packed();
}

test "the atlas refuses a mask of the wrong key kind, shape or variant by name" {
	const atlas = GlyphAtlas.create(64, 4);
	defer atlas.dispose();
	const alpha: Vec<uint8> = [255, 255, 255, 255];
	const coverage: GlyphKey = { ...maskKey(1, 2, 2), kind: PageKind.Coverage };
	const wrongKind = atlas.acquireMask(coverage, 2, 2, alpha);
	assert !wrongKind.ok;
	if (!wrongKind.ok) { assert wrongKind.error == AtlasError.KindNotBuilt; }
	const short = atlas.acquireMask(maskKey(1, 3, 2), 3, 2, alpha);
	assert !short.ok;
	if (!short.ok) { assert short.error == AtlasError.MaskBadShape; }
	const shifted: GlyphKey = { ...maskKey(1, 2, 2), variant: 1 };
	const variant = atlas.acquireMask(shifted, 2, 2, alpha);
	assert !variant.ok;
	if (!variant.ok) { assert variant.error == AtlasError.VariantOutOfRange; }
	assert atlas.pageCount() == 0;
}

function nextGlyphFrame(): void { beginGlyphFrame(glyphAtlas.frame + 1); }

test "an icon past its page draws its full size from one page-sized tile, however far it grows" {
	const slot: int32 = allocateIconPlacement(registered(DOT));
	defer releaseIconPlacement(slot);
	const drawnBefore: int32 = iconRasterizations();
	for (const side of [600.0, 1400.0, 5000.0] as float32[]) {
		nextGlyphFrame();
		const p = placeIcon(slot, side, side, identity2d(), 1.0);
		assert p.drawn && !p.refused;
		assert p.glyph.x == 0.0 && p.glyph.y == 0.0 && p.glyph.w == side && p.glyph.h == side;
	}
	const t: GlyphTile = glyphAtlas.tile(iconTile(slot));
	assert t.width == glyphAtlas.pageSize - 1 && t.height == t.width;
	assert texelAt(glyphAtlas, t, t.width / 2, t.height / 2) == 255;
	assert iconRasterizations() == drawnBefore + 1;
}

test "a wide icon past its page keeps its shape in the tile" {
	const slot: int32 = allocateIconPlacement(registered(SQUARE));
	defer releaseIconPlacement(slot);
	nextGlyphFrame();
	const p = placeIcon(slot, 1200.0, 300.0, identity2d(), 1.0);
	assert p.drawn && p.glyph.w == 1200.0 && p.glyph.h == 300.0;
	const t: GlyphTile = glyphAtlas.tile(iconTile(slot));
	assert t.width == glyphAtlas.pageSize - 1 && t.height == 256;
}

test "an icon whose scale animates keeps its tile, unsnapped, and takes its own once it is still" {
	const id: IconId = registered(DOT);
	const slot: int32 = allocateIconPlacement(id);
	defer releaseIconPlacement(slot);
	nextGlyphFrame();
	assert placeIcon(slot, 24.0, 24.0, trs2d(3.3, 4.6, 0.0, 1.0, 1.0), 2.0).drawn;
	const tile: int32 = iconTile(slot);
	const drawnBefore: int32 = iconRasterizations();
	const steps: int32 = 60;
	for (let i: int32 = 1; i <= steps; i++) {
		nextGlyphFrame();
		const k: float32 = 1.0 + 0.5 * (i as float32) / (steps as float32);
		const p = placeIcon(slot, 24.0, 24.0, trs2d(3.3, 4.6, 0.0, k, k), 2.0);
		assert iconTile(slot) == tile;
		assert approx(p.glyph.w, 48.0 * k) && approx(p.glyph.h, 48.0 * k);
	}
	console.log(`icon pulse: ${iconRasterizations() - drawnBefore} rasterizations in ${steps} frames`);
	assert iconRasterizations() == drawnBefore;
	const grown = trs2d(3.3, 4.6, 0.0, 1.5, 1.5);
	for (let i: int32 = 1; i < PICTURE_SETTLED_FRAMES; i++) {
		nextGlyphFrame();
		placeIcon(slot, 24.0, 24.0, grown, 2.0);
		assert iconTile(slot) == tile;
	}
	nextGlyphFrame();
	const still = placeIcon(slot, 24.0, 24.0, grown, 2.0);
	assert iconRasterizations() == drawnBefore + 1;
	assert glyphAtlas.tile(iconTile(slot)).width == 144;
	const fresh: int32 = allocateIconPlacement(id);
	defer releaseIconPlacement(fresh);
	assert placeIcon(fresh, 24.0, 24.0, grown, 2.0).glyph == still.glyph;
}

test "an icon that pops in from nothing always has a texel for each pixel it covers" {
	const slot: int32 = allocateIconPlacement(registered(DOT));
	defer releaseIconPlacement(slot);
	const drawnBefore: int32 = iconRasterizations();
	for (let i: int32 = 0; i <= 60; i++) {
		nextGlyphFrame();
		const k: float32 = (i as float32) / 60.0;
		const p = placeIcon(slot, 48.0, 48.0, trs2d(0.0, 0.0, 0.0, k, k), 1.0);
		if (!p.drawn) { continue; }
		assert (glyphAtlas.tile(iconTile(slot)).width as float32) >= p.glyph.w;
	}
	console.log(`icon pop-in: ${iconRasterizations() - drawnBefore} rasterizations in 60 frames`);
	assert iconRasterizations() - drawnBefore <= 8;
}

function frame(s: Scene2D): void {
	s.paint(200.0, 200.0, 1.0);
	frameEnd();
	s.clearChanges();
	s.retryRefused();
}

test "a resized icon asks for frames until it is still, then the scene rests" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	defer s.close();
	const n = s.add(s.icon(registered(DOT), 24.0, 24.0, rgba(1.0, 1.0, 1.0, 1.0)));
	frame(s);
	assert !s.isDirty();
	const drawnBefore: int32 = iconRasterizations();
	n.setScale(1.5);
	frame(s);
	assert s.isDirty() && iconRasterizations() == drawnBefore;
	let frames: int32 = 0;
	while (s.isDirty() && frames < 10) {
		frame(s);
		frames++;
	}
	assert frames == PICTURE_SETTLED_FRAMES;
	assert iconRasterizations() == drawnBefore + 1;
}

test "an icon two views draw at two sizes takes each size at once and asks for no frame" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	defer s.close();
	s.add(s.icon(registered(DOT), 24.0, 24.0, rgba(1.0, 1.0, 1.0, 1.0)));
	const mini = s.addView().setViewport(0.5, 0.0, 0.5, 0.5);
	mini.cam.zoom = 0.5;
	for (let i: int32 = 0; i < 3; i++) {
		frame(s);
		assert !s.isDirty();
	}
}
