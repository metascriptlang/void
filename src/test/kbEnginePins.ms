import { pinnedIn } from "./pins";

export const KB_ENGINE_PINS: string[] = [
	"configFixture 627426681",
	"lookupFixture 3214010748",
	"assets/font.ttf 4075363186",
	"tests/fonts/NotoColorEmoji-subset.ttf 1564313842",
	"tests/fonts/NotoSansSC-subset.ttf 668559323",
	"tests/fonts/cascadiaSubset.ttf 4015030430",
	"tests/fonts/cbdtBroken.ttf 645171564",
	"tests/fonts/cbdtFormats.ttf 3704547778",
	"tests/fonts/cbdtMixedDepth.ttf 645171564",
	"tests/fonts/cbdtSynthetic.ttf 645171564",
	"tests/fonts/cbdtUvsLast.ttf 645171564",
	"tests/fonts/cffSynthetic.otf 1197666705",
	"tests/fonts/colrForeground.ttf 1767020129",
	"tests/fonts/colrLigature.ttf 2957931917",
	"tests/fonts/colrSynthetic.ttf 1767020129",
	"tests/fonts/colrUnion.ttf 1767020129",
	"tests/fonts/colrV1Only.ttf 1767020129",
	"tests/fonts/ligatureFeatures.ttf 163377653",
	"tests/fonts/notoSansArabicSubset.ttf 3086269169",
	"tests/fonts/notoSansDevanagariSubset.ttf 3801847264",
	"tests/fonts/notoSansHebrewSubset.ttf 174356676",
	"tests/fonts/notoSansKhmerSubset.ttf 3638406433",
	"tests/fonts/notoSansThaiSubset.ttf 3137123394",
	"tests/fonts/sbixLoop.ttf 3704547778",
	"tests/fonts/sbixSynthetic.ttf 3704547778",
	"tests/fonts/shapeFixture.ttf 2729038673",
	"tests/fonts/symbolCollection.ttc 2892107716",
	"tests/fonts/textSymbol.ttf 2892107716",
	"tests/fonts/zeroLineHeight.ttf 1933951109",
	"tests/fonts/zeroThickness.ttf 1933951109",
	"tests/fonts/zeroedDecorations.ttf 2483454909",
];

export function kbEnginePinned(name: string): string {
	return pinnedIn(KB_ENGINE_PINS, name);
}
