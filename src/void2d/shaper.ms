export { ShapeDirection, ShapedGlyph } from "./shaper/types";
when (voidShaper) {
	export {
		shaperCompiled,
		shaperBegin,
		shaperTryBegin,
		shaperFeature,
		shaperCodepoint,
		shaperBreak,
		shaperEnd,
		shaperGlyph,
	} from "./shaper/pass";
} else {
	export {
		shaperCompiled,
		shaperBegin,
		shaperTryBegin,
		shaperFeature,
		shaperCodepoint,
		shaperBreak,
		shaperEnd,
		shaperGlyph,
	} from "./shaper/off";
}
