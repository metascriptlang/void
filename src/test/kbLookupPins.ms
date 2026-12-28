import { pinnedIn } from "./pins";

export const KB_LOOKUP_PINS: string[] = [
	"fixture 1129597620",
	"assets/font.ttf 4250833623",
	"tests/fonts/NotoSansSC-subset.ttf 3160072673",
	"tests/fonts/cascadiaSubset.ttf 728218293",
	"tests/fonts/ligatureFeatures.ttf 3093330252",
	"tests/fonts/notoSansArabicSubset.ttf 2046629335",
	"tests/fonts/notoSansDevanagariSubset.ttf 3993078093",
	"tests/fonts/notoSansHebrewSubset.ttf 4171418169",
	"tests/fonts/notoSansKhmerSubset.ttf 330778382",
	"tests/fonts/notoSansThaiSubset.ttf 3494626803",
];

export function kbLookupPinned(name: string): string {
	return pinnedIn(KB_LOOKUP_PINS, name);
}
