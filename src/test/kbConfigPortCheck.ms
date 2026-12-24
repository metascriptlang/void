import { kbFontFromMemory, kbFontIsValid } from "../void2d/kb/font";
import { KB_CONFIG_FIXTURE_HEX, KB_CONFIG_FIXTURE_VECTORS } from "./kbConfigFixtures";
import { KB_CONFIG_SCRIPTS, kbConfigDigestOf } from "./kbConfigCorpus";
import { kbConfigPinned } from "./kbConfigPins";
import { hexBytes } from "./hexText";

function digestOfBytes(bytes: uint8[], extra: float32[][]): uint32 {
	const font = kbFontFromMemory(bytes[0..bytes.length], 0);
	if (!kbFontIsValid(font)) { return 0; }
	return kbConfigDigestOf(font, KB_CONFIG_SCRIPTS, extra);
}

test "the kb shape config port reproduces the digest recorded from the C over the config fixture" {
	const got = digestOfBytes(hexBytes(KB_CONFIG_FIXTURE_HEX), KB_CONFIG_FIXTURE_VECTORS);
	assert `${got}` == kbConfigPinned("fixture");
}

when (js) {
} else {
	import { fontFileBytes } from "./fontFile";
	import { KB_CONFIG_PINS } from "./kbConfigPins";

	test "the kb shape config port reproduces the digests recorded from the C over the repo fonts" {
		let bad: int32 = 0;
		for (const pin of KB_CONFIG_PINS) {
			const path = pin.split(" ")[0];
			if (path == "fixture") { continue; }
			const got = digestOfBytes(fontFileBytes(path), []);
			if (`${got}` != kbConfigPinned(path)) {
				bad++;
				console.log(`DIFFERS ${path}: ${got} vs ${kbConfigPinned(path)}`);
			}
		}
		assert bad == 0;
	}
}
