import {
	loadFace,
	glyphIndex,
	pageTexel,
} from "../void2d/face";
import {
	GlyphAtlas,
	GlyphKey,
	GlyphTile,
	AtlasError,
	PageKind,
	SUBPIXEL_VARIANTS,
	GLYPH_GUTTER,
	quantizeX,
	snapBaseline,
	NO_GLYPH_PAGE,
} from "../void2d/glyphAtlas";
import { void2dGlyphPageCreate, void2dGlyphPageRelease, void2dGlyphPageUploadBox } from "../void2d/glyph";

let loadedFace: int32 = -1;

function testFace(): int32 {
	if (loadedFace < 0) { loadedFace = try loadFace("assets/font.ttf") catch -1; }
	return loadedFace;
}

function keyFor(face: int32, codepoint: int32, sizePx: float32, variant: int32): GlyphKey {
	return {
		kind: PageKind.Coverage,
		face: face,
		glyph: glyphIndex(face, codepoint),
		sizePx: sizePx,
		variant: variant,
		outline: 0,
	};
}

test "x quantizes to the nearest quarter device pixel, split into whole and variant" {
	assert quantizeX(10.0).whole == 10;
	assert quantizeX(10.0).variant == 0;
	assert quantizeX(10.24).whole == 10;
	assert quantizeX(10.24).variant == 1;
	assert quantizeX(10.5).variant == 2;
	assert quantizeX(10.74).variant == 3;
	assert quantizeX(10.875).whole == 11;
	assert quantizeX(10.875).variant == 0;
}

test "a negative device x keeps its variant in range" {
	assert quantizeX(-0.25).whole == -1;
	assert quantizeX(-0.25).variant == 3;
	assert quantizeX(-1.5).whole == -2;
	assert quantizeX(-1.5).variant == 2;
}

test "the baseline lands on the nearest whole device pixel" {
	assert snapBaseline(9.49) == 9;
	assert snapBaseline(9.5) == 10;
	assert snapBaseline(16.25) == 16;
	assert snapBaseline(-0.5) == 0;
}

test "the key separates face, glyph, size and variant" {
	const base: GlyphKey = {
		kind: PageKind.Coverage,
		face: 0,
		glyph: 36,
		sizePx: 16.25,
		variant: 0,
		outline: 0,
	};
	const variant: GlyphKey = { ...base, variant: 1 };
	const larger: GlyphKey = { ...base, sizePx: 16.5 };
	const glyph: GlyphKey = { ...base, glyph: 37 };
	const face: GlyphKey = { ...base, face: 1 };
	const nearbySize: float32 = 16.251;
	const nearby: GlyphKey = { ...base, sizePx: nearbySize };
	assert base.packed() != variant.packed();
	assert base.packed() != larger.packed();
	assert base.packed() != glyph.packed();
	assert base.packed() != face.packed();
	assert base.packed() == nearby.packed();
}

test "a coverage key packs to the bits it had before the kind lane" {
	const key: GlyphKey = {
		kind: PageKind.Coverage,
		face: 1,
		glyph: 36,
		sizePx: 16.25,
		variant: 3,
		outline: 0,
	};
	assert key.packed() == 0x0001002400041003;
}

test "the key separates the page kind and every kind other than coverage is refused by name" {
	const coverage: GlyphKey = {
		kind: PageKind.Coverage,
		face: 0,
		glyph: 36,
		sizePx: 16.0,
		variant: 0,
		outline: 0,
	};
	const sdf: GlyphKey = { ...coverage, kind: PageKind.Sdf };
	const rgba: GlyphKey = { ...coverage, kind: PageKind.Rgba };
	const mask: GlyphKey = { ...coverage, kind: PageKind.Mask };
	assert coverage.packed() != sdf.packed();
	assert sdf.packed() != rgba.packed();
	assert rgba.packed() != mask.packed();
	assert coverage.packed() != mask.packed();
	const atlas = GlyphAtlas.create(256, 2);
	defer atlas.dispose();
	for (const refused of [sdf, rgba, mask]) {
		const r = atlas.acquire(refused);
		assert !r.ok;
		if (!r.ok) { assert r.error == AtlasError.KindNotBuilt; }
	}
	assert atlas.pageCount() == 0;
	assert atlas.rasterizations == 0;
}

test "a variant past the subpixel steps is refused by name" {
	const face = testFace();
	const atlas = GlyphAtlas.create(256, 2);
	defer atlas.dispose();
	for (const variant of [SUBPIXEL_VARIANTS, 15, 16, -1]) {
		const r = atlas.acquire(keyFor(face, "g".code, 16.25, variant));
		assert !r.ok;
		if (!r.ok) { assert r.error == AtlasError.VariantOutOfRange; }
	}
}

test "a coverage tile lands on a coverage page" {
	const face = testFace();
	const atlas = GlyphAtlas.create(256, 2);
	defer atlas.dispose();
	const r = atlas.acquire(keyFor(face, "g".code, 16.25, 0));
	assert r.ok;
	if (r.ok) { assert atlas.pageKind(atlas.tile(r.value).page) == PageKind.Coverage; }
}

test "one key rasterizes once and is shared by reference" {
	const face = testFace();
	const atlas = GlyphAtlas.create(256, 2);
	defer atlas.dispose();
	const key = keyFor(face, "g".code, 16.25, 1);
	const first = atlas.acquire(key);
	const second = atlas.acquire(key);
	assert first.ok;
	assert second.ok;
	if (first.ok && second.ok) {
		assert first.value == second.value;
		assert atlas.tile(first.value).refs == 2;
	}
	assert atlas.rasterizations == 1;
}

test "a glyph tile holds coverage and its variants are distinct tiles" {
	const face = testFace();
	const atlas = GlyphAtlas.create(256, 2);
	defer atlas.dispose();
	const zero = atlas.acquire(keyFor(face, "H".code, 13.0, 0));
	const three = atlas.acquire(keyFor(face, "H".code, 13.0, 3));
	assert zero.ok;
	assert three.ok;
	if (zero.ok && three.ok) {
		assert zero.value != three.value;
		const t = atlas.tile(zero.value);
		assert t.width > 0;
		assert t.height > 0;
		assert t.top < 0;
		let covered: int32 = 0;
		for (let y = 0; y < t.height; y++) {
			for (let x = 0; x < t.width; x++) {
				if (pageTexel(atlas.pageHandle(t.page), t.x + x, t.y + y) > 0) {
					covered = covered + 1;
				}
			}
		}
		assert covered > 0;
		assert pageTexel(atlas.pageHandle(t.page), t.x + t.width, t.y) == 0;
	}
	assert atlas.rasterizations == 2;
}

test "an empty glyph is cached without a tile on any page" {
	const face = testFace();
	const atlas = GlyphAtlas.create(256, 1);
	defer atlas.dispose();
	const space = atlas.acquire(keyFor(face, " ".code, 13.0, 0));
	assert space.ok;
	if (space.ok) {
		assert atlas.tile(space.value).page == NO_GLYPH_PAGE;
		assert atlas.tile(space.value).width == 0;
	}
	assert atlas.pageCount() == 0;
}

test "a new empty glyph takes the record of one nothing shows any more" {
	const face = testFace();
	const atlas = GlyphAtlas.create(256, 1);
	defer atlas.dispose();
	const shown = atlas.acquire(keyFor(face, " ".code, 9.0, 0));
	assert shown.ok;
	for (let size: int32 = 10; size < 74; size++) {
		const key = keyFor(face, " ".code, size as float32, size % SUBPIXEL_VARIANTS);
		const first = atlas.acquire(key);
		const second = atlas.acquire(key);
		assert first.ok && second.ok && first.value == second.value;
		atlas.release(first.value);
		atlas.release(second.value);
		const made = atlas.rasterizations;
		const again = atlas.acquire(key);
		assert again.ok && atlas.rasterizations == made;
		atlas.release(again.value);
		assert atlas.tileSlots() == 2;
	}
	assert atlas.cached(keyFor(face, " ".code, 9.0, 0)) && atlas.tile(shown.value).refs == 1;
}

test "a glyph larger than a page is refused, not clipped" {
	const face = testFace();
	const atlas = GlyphAtlas.create(64, 1);
	defer atlas.dispose();
	const huge = atlas.acquire(keyFor(face, "W".code, 200.0, 0));
	assert !huge.ok;
	if (!huge.ok) { assert huge.error == AtlasError.TooLarge; }
}

function fillUntilFull(atlas: GlyphAtlas, face: int32): Vec<int32> {
	let out: Vec<int32> = new Array(0);
	for (let c = "A".code; c <= "Z".code; c++) {
		const r = atlas.acquire(keyFor(face, c, 40.0, 0));
		if (!r.ok) { return out; }
		out.push(r.value);
	}
	return out;
}

test "live tiles keep their page, so a full atlas fails loud" {
	const face = testFace();
	const atlas = GlyphAtlas.create(64, 1);
	defer atlas.dispose();
	const held = fillUntilFull(atlas, face);
	assert (held.length as int32) < 26;
	const next = atlas.acquire(keyFor(face, "Z".code, 41.0, 0));
	assert !next.ok;
	if (!next.ok) { assert next.error == AtlasError.Full; }
	assert atlas.reclaims == 0;
}

test "a page with no live tile is reclaimed whole and bytes stay bounded" {
	const face = testFace();
	const atlas = GlyphAtlas.create(64, 1);
	defer atlas.dispose();
	const held = fillUntilFull(atlas, face);
	const slots = atlas.tileSlots();
	for (const index of held) { atlas.release(index); }
	const next = atlas.acquire(keyFor(face, "Q".code, 41.0, 0));
	assert next.ok;
	assert atlas.reclaims == 1;
	assert atlas.pageCount() == 1;
	assert atlas.residentBytes() == 64 * 64;
	assert atlas.tileSlots() == slots;
	const again = atlas.acquire(keyFor(face, "A".code, 40.0, 0));
	assert again.ok;
	assert atlas.rasterizations == (held.length as int32) + 2;
}

test "a page's occupancy is the area its tiles were placed in, and a reclaim empties it" {
	const face = testFace();
	const atlas = GlyphAtlas.create(64, 1);
	defer atlas.dispose();
	const first = atlas.acquire(keyFor(face, "A".code, 40.0, 0));
	assert first.ok;
	const a = atlas.tile(first.value);
	const placedA: float32 = ((a.width + GLYPH_GUTTER) * (a.height + GLYPH_GUTTER)) as float32;
	assert atlas.occupancy(a.page) == placedA / 4096.0;
	const held = fillUntilFull(atlas, face);
	assert atlas.occupancy(a.page) > placedA / 4096.0;
	assert atlas.occupancy(a.page) <= 1.0;
	atlas.release(first.value);
	for (const index of held) { atlas.release(index); }
	const next = atlas.acquire(keyFor(face, "Q".code, 41.0, 0));
	assert next.ok;
	assert atlas.reclaims == 1;
	const q = atlas.tile(next.value);
	const placedQ: float32 = ((q.width + GLYPH_GUTTER) * (q.height + GLYPH_GUTTER)) as float32;
	assert atlas.occupancy(q.page) == placedQ / 4096.0;
}

test "an atlas under its page limit reclaims its own page when the process has no slot left" {
	const face = testFace();
	const atlas = GlyphAtlas.create(64, 4);
	defer atlas.dispose();
	const first = atlas.acquire(keyFor(face, "A".code, 40.0, 0));
	assert first.ok;
	if (first.ok) { atlas.release(first.value); }
	assert atlas.pageCount() == 1;
	let slots: Vec<int32> = new Array(0);
	let handle: int32 = void2dGlyphPageCreate(16, PageKind.Coverage as int32);
	while (handle >= 0) {
		slots.push(handle);
		handle = void2dGlyphPageCreate(16, PageKind.Coverage as int32);
	}
	const next = atlas.acquire(keyFor(face, "Q".code, 41.0, 0));
	for (const slot of slots) { assert void2dGlyphPageRelease(slot) == 0; }
	assert next.ok;
	assert atlas.reclaims == 1;
}

test "a page drawn from in this frame is not reclaimed until the next frame" {
	const face = testFace();
	const atlas = GlyphAtlas.create(64, 1);
	defer atlas.dispose();
	atlas.beginFrame(7);
	const held = fillUntilFull(atlas, face);
	atlas.markDrawn(atlas.tile(held[0]).page);
	for (const index of held) { atlas.release(index); }
	const blocked = atlas.acquire(keyFor(face, "Q".code, 41.0, 0));
	assert !blocked.ok;
	if (!blocked.ok) { assert blocked.error == AtlasError.Full; }
	assert atlas.reclaims == 0;
	atlas.beginFrame(8);
	const next = atlas.acquire(keyFor(face, "Q".code, 41.0, 0));
	assert next.ok;
	assert atlas.reclaims == 1;
}

test "a later bracket's glyph joins a page uploaded this frame, and only its box uploads again" {
	const face = testFace();
	const atlas = GlyphAtlas.create(64, 2);
	defer atlas.dispose();
	atlas.beginFrame(3);
	const first = atlas.acquire(keyFor(face, "A".code, 20.0, 0));
	assert first.ok;
	const page = atlas.tile(first.value).page;
	assert atlas.takePageUpload(page);
	atlas.markDrawn(page);
	const second = atlas.acquire(keyFor(face, "B".code, 20.0, 0));
	assert second.ok;
	const placed = atlas.tile(second.value);
	assert placed.page == page;
	assert atlas.pageCount() == 1;
	assert atlas.takePageUpload(page);
	const box = void2dGlyphPageUploadBox(atlas.pageHandle(page) as int32);
	assert box[0] <= placed.x && box[1] <= placed.y;
	assert box[2] >= placed.x + placed.width && box[3] >= placed.y + placed.height;
	assert (box[2] - box[0]) * (box[3] - box[1]) < 64 * 64;
	assert !atlas.takePageUpload(page);
}

test "twenty brackets of distinct labels in one frame share one page" {
	const face = testFace();
	const atlas = GlyphAtlas.create(512, 16);
	defer atlas.dispose();
	atlas.beginFrame(5);
	for (let label: int32 = 0; label < 20; label++) {
		const digits: string = `${label * 37 + 101}`;
		for (let i: int32 = 0; i < digits.length; i++) {
			const r = atlas.acquire(keyFor(face, digits.charCodeAt(i), 20.0 + (label as float32), 0));
			assert r.ok;
			if (!r.ok) { return; }
			const page = atlas.tile(r.value).page;
			atlas.takePageUpload(page);
			atlas.markDrawn(page);
		}
	}
	assert atlas.pageCount() == 1;
}

test "a page uploaded this frame but not drawn from is reclaimed in that frame" {
	const face = testFace();
	const atlas = GlyphAtlas.create(64, 1);
	defer atlas.dispose();
	const held = fillUntilFull(atlas, face);
	for (const index of held) { atlas.release(index); }
	assert atlas.takePageUpload(atlas.tile(held[0]).page);
	const next = atlas.acquire(keyFor(face, "Q".code, 41.0, 0));
	assert next.ok;
	assert atlas.reclaims == 1;
}

// Same-glyph tiles whose sizes differ by 1/64 px share one box, give or take a pixel; the key at
// the smallest size, kept back, fits any of their slots but not the page they filled.
function fillSame(atlas: GlyphAtlas, face: int32): Vec<int32> {
	let out: Vec<int32> = new Array(0);
	for (let k = 1; k < 200; k++) {
		const r = atlas.acquire(keyFor(face, "o".code, 30.0 + (k as float32) / 64.0, 0));
		if (!r.ok) { return out; }
		out.push(r.value);
	}
	return out;
}

function keptBack(face: int32): GlyphKey { return keyFor(face, "o".code, 30.0, 0); }

function tileAt(atlas: GlyphAtlas, index: int32): GlyphTile { return atlas.tile(index); }

function inside(t: GlyphTile, x: int32, y: int32): boolean {
	return t.page != NO_GLYPH_PAGE && x >= t.x && x < t.x + t.width && y >= t.y && y < t.y + t.height;
}

test "at the page cap, a new glyph takes the space of cached tiles no label holds, beside a live one" {
	const face = testFace();
	const atlas = GlyphAtlas.create(64, 1);
	defer atlas.dispose();
	atlas.beginFrame(1);
	const held = fillSame(atlas, face);
	assert (held.length as int32) >= 3;
	const live: GlyphTile = tileAt(atlas, held[0]);
	let gone: Vec<GlyphTile> = new Array(0);
	for (let k = 1; k < (held.length as int32); k++) {
		gone.push(tileAt(atlas, held[k]));
		atlas.release(held[k]);
	}
	atlas.beginFrame(2);
	const next = atlas.acquire(keptBack(face));
	assert next.ok;
	if (!next.ok) { return; }
	assert atlas.pageCount() == 1 && atlas.reclaims == 0 && atlas.evictions >= 1;
	const still: GlyphTile = tileAt(atlas, held[0]);
	assert still.refs == 1 && still.page == live.page && still.x == live.x && still.y == live.y;
	const fresh: GlyphTile = tileAt(atlas, next.value);
	const handle = atlas.pageHandle(fresh.page);
	for (const old of gone) {
		let lit: int32 = 0;
		for (let y = old.y; y < old.y + old.height; y++) {
			for (let x = old.x; x < old.x + old.width; x++) {
				if (inside(fresh, x, y) || inside(still, x, y)) { continue; }
				if (pageTexel(handle, x, y) != 0) { lit = lit + 1; }
			}
		}
		if (atlas.index.get(old.key) === null) { assert lit == 0; }
	}
	for (let y = fresh.y; y <= fresh.y + fresh.height; y++) {
		assert pageTexel(handle, fresh.x + fresh.width, y) == 0;
	}
}

test "a tile released in this frame is not evicted until the next frame" {
	const face = testFace();
	const atlas = GlyphAtlas.create(64, 1);
	defer atlas.dispose();
	atlas.beginFrame(1);
	const held = fillSame(atlas, face);
	for (let k = 1; k < (held.length as int32); k++) { atlas.release(held[k]); }
	const blocked = atlas.acquire(keptBack(face));
	assert !blocked.ok;
	if (!blocked.ok) { assert blocked.error == AtlasError.Full; }
	assert atlas.evictions == 0;
	atlas.beginFrame(2);
	assert atlas.acquire(keptBack(face)).ok;
}

test "eviction takes the tiles released longest ago first" {
	const face = testFace();
	const atlas = GlyphAtlas.create(64, 1);
	defer atlas.dispose();
	atlas.beginFrame(1);
	const held = fillSame(atlas, face);
	assert (held.length as int32) >= 3;
	let keys: Vec<uint64> = new Array(0);
	for (let k = 1; k < (held.length as int32); k++) {
		atlas.beginFrame(k);
		keys.push(tileAt(atlas, held[k]).key);
		atlas.release(held[k]);
	}
	atlas.beginFrame(100);
	assert atlas.acquire(keptBack(face)).ok;
	assert atlas.evictions >= 1;
	let sawKept: boolean = false;
	for (let k = 0; k < (keys.length as int32); k++) {
		const evicted: boolean = atlas.index.get(keys[k]) === null;
		if (evicted) { assert !sawKept; } else { sawKept = true; }
	}
	console.log(`atlas lru: ${keys.length} released, ${atlas.evictions} evicted`);
	assert atlas.index.get(keys[0]) === null;
}
