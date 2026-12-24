import { KB_LOOKUP_FIXTURE_HEX, KB_LOOKUP_WORDS } from "./kbLookupFixtures";
import { kbLookupDigestOfBytes } from "./kbLookupDigest";
import { kbLookupPinned } from "./kbLookupPins";
import { hexBytes } from "./hexText";

test "the kb lookup port reproduces the digest recorded from the C over the lookup fixture" {
	const got = kbLookupDigestOfBytes(hexBytes(KB_LOOKUP_FIXTURE_HEX), 0, KB_LOOKUP_WORDS, 9, 16);
	assert `${got}` == kbLookupPinned("fixture");
}

when (js) {
} else {
	import { fontFileBytes } from "./fontFile";
	import { KB_LOOKUP_PINS } from "./kbLookupPins";

	test "the kb lookup port reproduces the digests recorded from the C over the repo fonts" {
		let bad: int32 = 0;
		for (const pin of KB_LOOKUP_PINS) {
			const path = pin.split(" ")[0];
			if (path == "fixture") { continue; }
			const got = kbLookupDigestOfBytes(fontFileBytes(path), 0, [], 3, 16);
			if (`${got}` != kbLookupPinned(path)) {
				bad++;
				console.log(`DIFFERS ${path}: ${got} vs ${kbLookupPinned(path)}`);
			}
		}
		assert bad == 0;
	}
}
