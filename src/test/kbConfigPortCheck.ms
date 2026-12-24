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
	import { sfntSourceRead, sfntSourceSize } from "../void2d/sfntSource";
	import { KB_CONFIG_PINS } from "./kbConfigPins";

	function readBytes(path: string): uint8[] {
		const size = sfntSourceSize(path);
		if (size < 0) { throw new Error(`cannot read ${path}`); }
		const bytes: uint8[] = new Array<uint8>(size as int32);
		if (size > 0 && !sfntSourceRead(path, 0, bytes)) { throw new Error(`cannot read ${path}`); }
		return bytes;
	}

	test "the kb shape config port reproduces the digests recorded from the C over the repo fonts" {
		let bad: int32 = 0;
		for (const pin of KB_CONFIG_PINS) {
			const path = pin.split(" ")[0];
			if (path == "fixture") { continue; }
			const got = digestOfBytes(readBytes(path), []);
			if (`${got}` != kbConfigPinned(path)) {
				bad++;
				console.log(`DIFFERS ${path}: ${got} vs ${kbConfigPinned(path)}`);
			}
		}
		assert bad == 0;
	}
}
