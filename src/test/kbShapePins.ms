import { pinnedIn } from "./pins";

export const KB_SHAPE_PINS: string[] = [
	"configFixture 299380517",
	"lookupFixture 3028861780",
	"assets/font.ttf 3133320350",
	"tests/fonts/NotoColorEmoji-subset.ttf 3266839175",
	"tests/fonts/NotoSansSC-subset.ttf 179081432",
	"tests/fonts/cascadiaSubset.ttf 1926541618",
	"tests/fonts/cbdtBroken.ttf 1519105020",
	"tests/fonts/cbdtFormats.ttf 1841653431",
	"tests/fonts/cbdtMixedDepth.ttf 1519105020",
	"tests/fonts/cbdtSynthetic.ttf 1519105020",
	"tests/fonts/cbdtUvsLast.ttf 1519105020",
	"tests/fonts/cffSynthetic.otf 1604886394",
	"tests/fonts/colrForeground.ttf 1738468714",
	"tests/fonts/colrLigature.ttf 934711158",
	"tests/fonts/colrSynthetic.ttf 1738468714",
	"tests/fonts/colrUnion.ttf 1738468714",
	"tests/fonts/colrV1Only.ttf 1738468714",
	"tests/fonts/ligatureFeatures.ttf 2869902180",
	"tests/fonts/notoSansArabicSubset.ttf 569718246",
	"tests/fonts/notoSansDevanagariSubset.ttf 2252491015",
	"tests/fonts/notoSansHebrewSubset.ttf 1211698804",
	"tests/fonts/notoSansKhmerSubset.ttf 1621833710",
	"tests/fonts/notoSansThaiSubset.ttf 1819274290",
	"tests/fonts/sbixLoop.ttf 1841653431",
	"tests/fonts/sbixSynthetic.ttf 1841653431",
	"tests/fonts/shapeFixture.ttf 2515260595",
	"tests/fonts/symbolCollection.ttc 346239684",
	"tests/fonts/textSymbol.ttf 346239684",
	"tests/fonts/zeroLineHeight.ttf 3017348898",
	"tests/fonts/zeroThickness.ttf 3017348898",
	"tests/fonts/zeroedDecorations.ttf 2140869357",
];

export function kbShapePinned(name: string): string {
	return pinnedIn(KB_SHAPE_PINS, name);
}
