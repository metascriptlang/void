import { pinnedIn } from "./pins";

export const KB_SHAPE_PINS: string[] = [
	"configFixture 1675987951",
	"lookupFixture 2482017432",
	"assets/font.ttf 2355799366",
	"tests/fonts/NotoColorEmoji-subset.ttf 3023011229",
	"tests/fonts/NotoSansSC-subset.ttf 3395171410",
	"tests/fonts/cascadiaSubset.ttf 3759878096",
	"tests/fonts/cbdtBroken.ttf 3585124242",
	"tests/fonts/cbdtFormats.ttf 900994071",
	"tests/fonts/cbdtMixedDepth.ttf 3585124242",
	"tests/fonts/cbdtSynthetic.ttf 3585124242",
	"tests/fonts/cbdtUvsLast.ttf 3585124242",
	"tests/fonts/cffSynthetic.otf 2273596288",
	"tests/fonts/colrForeground.ttf 1412119268",
	"tests/fonts/colrLigature.ttf 4168167510",
	"tests/fonts/colrSynthetic.ttf 1412119268",
	"tests/fonts/colrUnion.ttf 1412119268",
	"tests/fonts/colrV1Only.ttf 1412119268",
	"tests/fonts/ligatureFeatures.ttf 487230658",
	"tests/fonts/notoSansArabicSubset.ttf 2296719410",
	"tests/fonts/notoSansDevanagariSubset.ttf 1746195111",
	"tests/fonts/notoSansHebrewSubset.ttf 740300992",
	"tests/fonts/notoSansKhmerSubset.ttf 3892596790",
	"tests/fonts/notoSansThaiSubset.ttf 2784776346",
	"tests/fonts/sbixLoop.ttf 900994071",
	"tests/fonts/sbixSynthetic.ttf 900994071",
	"tests/fonts/shapeFixture.ttf 3393251433",
	"tests/fonts/symbolCollection.ttc 787332826",
	"tests/fonts/textSymbol.ttf 787332826",
	"tests/fonts/zeroLineHeight.ttf 602128252",
	"tests/fonts/zeroThickness.ttf 602128252",
	"tests/fonts/zeroedDecorations.ttf 2486353667",
];

export function kbShapePinned(name: string): string {
	return pinnedIn(KB_SHAPE_PINS, name);
}
