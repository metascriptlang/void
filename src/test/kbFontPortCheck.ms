import { FIXTURE_NAMES, FIXTURE_HEX } from "./sfntPortFixtures";
import { COLOUR_FIXTURE_NAMES, COLOUR_FIXTURE_HEX } from "./colourFaceFixtures";
import { kbFontDigestOf } from "./kbFontDigest";
import { KB_FONT_PINS } from "./kbFontPins";
import { hexBytes } from "./hexText";

function pinOf(name: string): string[] {
	for (const pin of KB_FONT_PINS) {
		const parts = pin.split(" ");
		if (parts[0] == name) { return parts; }
	}
	return [name, "unpinned", "-"];
}

function pinned(name: string): string {
	return pinOf(name)[1];
}

function skipsOf(name: string): int32[] {
	let skips: int32[] = [];
	const list = pinOf(name)[2];
	if (list != "-") {
		for (const part of list.split(",")) { skips.push(parseInt(part) as int32); }
	}
	return skips;
}

function check(names: string[], hexes: string[]): int32 {
	let bad: int32 = 0;
	for (let f: int32 = 0; f < (hexes.length as int32); f++) {
		const got = kbFontDigestOf(hexBytes(hexes[f]), skipsOf(names[f]));
		if (`${got}` != pinned(names[f])) {
			bad++;
			console.log(`DIFFERS ${names[f]}: ${got} vs ${pinned(names[f])}`);
		}
	}
	return bad;
}

test "the kb font port reproduces the digests recorded from the C over the byte fixtures" {
	assert FIXTURE_NAMES.length == FIXTURE_HEX.length;
	assert COLOUR_FIXTURE_NAMES.length == COLOUR_FIXTURE_HEX.length;
	assert KB_FONT_PINS.length >= FIXTURE_NAMES.length + COLOUR_FIXTURE_NAMES.length;
	const bad = check(FIXTURE_NAMES, FIXTURE_HEX) + check(COLOUR_FIXTURE_NAMES, COLOUR_FIXTURE_HEX);
	assert bad == 0;
}

when (js) {
} else {
	import { fontFilesIn } from "./fontFolder";
	import { fontFileBytes } from "./fontFile";

	function fontFiles(): string[] {
		return [
			"assets/font.ttf", ...fontFilesIn("tests/fonts/"), ...fontFilesIn("tests/fonts/cmap/"),
		];
	}

	test "the kb font port reproduces the digests recorded from the C over the repo font files" {
		let bad: int32 = 0;
		for (const path of fontFiles()) {
			const got = kbFontDigestOf(fontFileBytes(path), skipsOf(path));
			if (`${got}` != pinned(path)) {
				bad++;
				console.log(`DIFFERS ${path}: ${got} vs ${pinned(path)}`);
			}
		}
		assert bad == 0;
	}
}
