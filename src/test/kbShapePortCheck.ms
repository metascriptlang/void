import { KbFont, kbFontFromMemory, kbFontIsValid } from "../void2d/kb/font";
import { KB_CONFIG_FIXTURE_HEX } from "./kbConfigFixtures";
import { KB_LOOKUP_FIXTURE_HEX } from "./kbLookupFixtures";
import { kbShapeDigestOf } from "./kbShapeCorpus";
import { kbShapePinned } from "./kbShapePins";
import { hexBytes } from "./hexText";

const PER_POOL: int32 = 4;

function digestOfBytes(bytes: uint8[], fallback: KbFont): uint32 {
	const font = kbFontFromMemory(bytes[0..bytes.length], 0);
	if (!kbFontIsValid(font)) { return 0; }
	return kbShapeDigestOf(font, fallback, PER_POOL);
}

test "the kb shape context port reproduces the digest recorded from the C over the config fixture" {
	const lookup = hexBytes(KB_LOOKUP_FIXTURE_HEX);
	const got = digestOfBytes(hexBytes(KB_CONFIG_FIXTURE_HEX),
		kbFontFromMemory(lookup[0..lookup.length], 0));
	assert `${got}` == kbShapePinned("configFixture");
}

test "the kb shape context port reproduces the digest recorded from the C over the lookup fixture" {
	const config = hexBytes(KB_CONFIG_FIXTURE_HEX);
	const got = digestOfBytes(hexBytes(KB_LOOKUP_FIXTURE_HEX),
		kbFontFromMemory(config[0..config.length], 0));
	assert `${got}` == kbShapePinned("lookupFixture");
}

when (js) {
} else {
	import { fontFileBytes } from "./fontFile";
	import { KB_SHAPE_PINS } from "./kbShapePins";

	test "the kb shape context port reproduces the digests recorded from the C over the repo fonts" {
		const asset = fontFileBytes("assets/font.ttf");
		const fallback = kbFontFromMemory(asset[0..asset.length], 0);
		let bad: int32 = 0;
		for (const pin of KB_SHAPE_PINS) {
			const path = pin.split(" ")[0];
			if (path == "configFixture" || path == "lookupFixture") { continue; }
			const got = digestOfBytes(fontFileBytes(path), fallback);
			if (`${got}` != kbShapePinned(path)) {
				bad++;
				console.log(`DIFFERS ${path}: ${got} vs ${kbShapePinned(path)}`);
			}
		}
		assert bad == 0;
	}
}
