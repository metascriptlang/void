import {
	GlyphAtlas,
	GlyphKey,
	GlyphTile,
	PageKind,
	acquireOutline,
	acquireSdf,
	acquireSdfOutline,
} from "../void2d/glyphAtlas";
import { BASE_PX, GlyphTexels, Measure, Subject, measureFields, tileTexels } from "./sdfMeasure";

const OUTLINE_LOCAL: float32 = 1.5;
const SDF_LANE: int32 = 24;

const fields: GlyphAtlas = GlyphAtlas.create(1024, 3);
const references: GlyphAtlas = GlyphAtlas.create(1024, 3);

function measure(zoom: float32, degrees: float32): Measure {
	return measureField(zoom, degrees, false);
}

function coverageOf(subject: Subject, sizePx: float32): GlyphTexels {
	const key: GlyphKey = {
		kind: PageKind.Coverage, face: subject.face, glyph: subject.glyph, sizePx: sizePx,
		variant: 0, outline: Math.floor(OUTLINE_LOCAL * sizePx / BASE_PX * 4.0 + 0.5) as int32,
	};
	const reference = references.acquireOutline(key);
	if (!reference.ok) {
		console.log(`sdfOutlineOracle: reference tile of glyph ${subject.glyph} was refused`);
		unreachable;
	}
	const tile: GlyphTile = references.tile(reference.value);
	references.release(reference.value);
	return tileTexels(references, tile);
}

function measureField(zoom: float32, degrees: float32, plain: boolean): Measure {
	return measureFields(zoom, degrees, (subject: Subject): GlyphTexels => {
		const acquired = plain
			? fields.acquireSdf(subject.face, subject.glyph)
			: fields.acquireSdfOutline(subject.face, subject.glyph, SDF_LANE);
		if (!acquired.ok) {
			console.log(`sdfOutlineOracle: glyph ${subject.glyph} was refused`);
			unreachable;
		}
		const tile: GlyphTile = fields.tile(acquired.value);
		fields.release(acquired.value);
		return tileTexels(fields, tile);
	}, coverageOf);
}

test "one 32 px outline field reads as the coverage outline within the measured bounds" {
	for (const zoom of [0.5, 1.0, 2.0, 3.0, 4.0]) {
		for (const degrees of [0.0, 17.0, 45.0, 90.0]) {
			const m = measure(zoom as float32, degrees as float32);
			console.log(
				`sdfOutlineOracle zoom ${zoom} rot ${degrees}: ` +
				`mae ${m.mae} p99 ${m.p99} ink ${m.ink} px ${m.pixels}`,
			);
			assert m.pixels > 400;
			assert m.ink > 0.96 && m.ink < 1.02;
			if (zoom < 1.0) {
				assert m.mae < 0.04;
				assert m.p99 < 0.30;
			} else {
				assert m.mae < 0.016;
				assert m.p99 < 0.14;
			}
		}
	}
}

test "the control: the field without its outline bias fails the same bounds" {
	for (const degrees of [0.0, 17.0, 45.0]) {
		const m = measureField(2.0, degrees as float32, true);
		console.log(`sdfOutlineOracle control rot ${degrees}: mae ${m.mae} ink ${m.ink}`);
		assert m.mae > 0.05;
		assert m.ink < 0.8;
	}
}
