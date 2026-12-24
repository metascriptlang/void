import {
	void2dGlyphRasterize,
	void2dGlyphPageCreate,
} from "../void2d/glyph";
import { glyphBox } from "../void2d/glyphBoxes";
import { GlyphAtlas, GlyphPageHandle, GlyphTile, acquireSdf } from "../void2d/glyphAtlas";
import { GlyphTexels, Measure, Subject, measureFields, pageBytes, tileTexels } from "./sdfMeasure";

let coveragePage: int32 = -1;
const atlas: GlyphAtlas = GlyphAtlas.create(1024, 4);

function referencePage(): int32 {
	if (coveragePage < 0) { coveragePage = void2dGlyphPageCreate(1024, 0); }
	return coveragePage;
}

function fieldOf(subject: Subject): GlyphTexels {
	const acquired = atlas.acquireSdf(subject.face, subject.glyph);
	if (!acquired.ok) {
		console.log(`sdfOracle: glyph ${subject.glyph} of face ${subject.face} was refused`);
		unreachable;
	}
	const t: GlyphTile = atlas.tile(acquired.value);
	atlas.release(acquired.value);
	return tileTexels(atlas, t);
}

function coverageOf(subject: Subject, sizePx: float32): GlyphTexels {
	const box = glyphBox(subject.face, subject.glyph, sizePx, 0.0);
	const width: int32 = box[2] - box[0];
	const height: int32 = box[3] - box[1];
	const page: int32 = referencePage();
	if (width > 0 && height > 0) {
		void2dGlyphRasterize(subject.face, subject.glyph, sizePx, 0.0, page, 0, 0, width, height);
	}
	return {
		left: box[0], top: box[1], width, height,
		bytes: pageBytes(page as GlyphPageHandle, 0, 0, width, height),
	};
}

function measure(zoom: float32, degrees: float32): Measure {
	return measureFields(zoom, degrees, fieldOf, coverageOf);
}

test "one 32 px field reads as true coverage within the measured bounds at every zoom and turn" {
	for (const zoom of [0.5, 1.0, 2.0, 3.0, 4.0]) {
		for (const degrees of [0.0, 17.0, 45.0, 90.0]) {
			const m = measure(zoom as float32, degrees as float32);
			console.log(
				`sdfOracle zoom ${zoom} rot ${degrees}: ` +
				`mae ${m.mae} p99 ${m.p99} ink ${m.ink} px ${m.pixels}`,
			);
			assert m.pixels > 400;
			assert m.mae < 0.075;
			assert m.p99 < 0.40;
			assert m.ink > 0.94 && m.ink < 1.07;
			if (zoom >= 2.0) { assert m.mae < 0.045; }
		}
	}
}
