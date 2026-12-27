import { glyphIndex, loadFace, pageTexel } from "../void2d/face";
import { AtlasError, GlyphAtlas, GlyphKey, PageKind } from "../void2d/glyphAtlas";
import {
	void2dGlyphPageHeight, void2dGlyphPageLiveCount, void2dGlyphPageSize,
} from "../void2d/glyph";
import { approx } from "./helpers";

const PAGE: int32 = 64;
const DEVICE_SIDE: int32 = 512;

let inter: int32 = -1;

function letter(codepoint: int32, sizePx: float32): GlyphKey {
	if (inter < 0) { inter = try loadFace("assets/font.ttf") catch -1; }
	return {
		kind: PageKind.Coverage, face: inter, glyph: glyphIndex(inter, codepoint), sizePx: sizePx,
		variant: 0, outline: 0,
	};
}

test "a glyph larger than a page draws from a page of its own size" {
	const atlas = GlyphAtlas.create(PAGE, 1, DEVICE_SIDE);
	defer atlas.dispose();
	const small = try atlas.acquire(letter("a".code, 20.0)) catch -1;
	const big = try atlas.acquire(letter("H".code, 300.0)) catch -1;
	assert small >= 0 && big >= 0;
	const t = atlas.tile(big);
	const page: int32 = atlas.pageHandle(t.page) as int32;
	assert t.page != atlas.tile(small).page;
	assert t.x == 0 && t.y == 0 && t.height > PAGE;
	assert void2dGlyphPageSize(page) == t.width + 1;
	assert void2dGlyphPageHeight(page) == t.height + 1;
	assert pageTexel(atlas.pageHandle(t.page), t.width / 2, t.height / 2) == 255;
	assert pageTexel(atlas.pageHandle(t.page), t.width / 2, 2) == 0;
	const next = try atlas.acquire(letter("b".code, 20.0)) catch -1;
	assert atlas.tile(next).page == atlas.tile(small).page;
}

test "a glyph the device cannot hold is refused, and nothing is kept for it" {
	const atlas = GlyphAtlas.create(PAGE, 1, DEVICE_SIDE);
	defer atlas.dispose();
	const refused = atlas.acquire(letter("H".code, 1000.0));
	assert !refused.ok;
	if (!refused.ok) { assert refused.error == AtlasError.TooLarge; }
	assert atlas.pageCount() == 0 && atlas.tileSlots() == 0;
}

test "a page of its own goes the frame after nothing holds its glyph, and its place is reused" {
	const atlas = GlyphAtlas.create(PAGE, 1, DEVICE_SIDE);
	defer atlas.dispose();
	const before: int32 = void2dGlyphPageLiveCount();
	let held: int32 = -1;
	for (let frame: int32 = 1; frame <= 60; frame++) {
		atlas.beginFrame(frame);
		const drawn = try atlas.acquire(letter("H".code, 200.0 + (frame as float32))) catch -1;
		assert drawn >= 0;
		atlas.markDrawn(atlas.tile(drawn).page);
		if (held >= 0) { atlas.release(held); }
		held = drawn;
		assert void2dGlyphPageLiveCount() - before <= 2;
	}
	atlas.beginFrame(61);
	assert void2dGlyphPageLiveCount() == before + 1;
	atlas.release(held);
	atlas.beginFrame(61);
	assert void2dGlyphPageLiveCount() == before + 1;
	atlas.beginFrame(62);
	assert void2dGlyphPageLiveCount() == before;
	assert atlas.pageCount() <= 2 && atlas.residentBytes() == 0;
}

test "a tile reads its page by the page's own size" {
	const atlas = GlyphAtlas.create(PAGE, 1, DEVICE_SIDE);
	defer atlas.dispose();
	const first = try atlas.acquire(letter("a".code, 20.0)) catch -1;
	const second = try atlas.acquire(letter("b".code, 20.0)) catch -1;
	const big = try atlas.acquire(letter("H".code, 300.0)) catch -1;
	assert first >= 0 && second >= 0 && big >= 0;
	const shared = atlas.tile(second);
	const alone = atlas.tile(big);
	assert shared.x + shared.y > 0;
	assert shared.u0 * 64.0 == (shared.x as float32) && shared.v0 * 64.0 == (shared.y as float32);
	assert shared.u1 * 64.0 == ((shared.x + shared.width) as float32);
	assert alone.u0 == 0.0 && alone.v0 == 0.0;
	assert approx(alone.u1 * ((alone.width + 1) as float32), alone.width as float32);
	assert approx(alone.v1 * ((alone.height + 1) as float32), alone.height as float32);
}
