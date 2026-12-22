import { Scene2D, NodeRef, setFont } from "../void2d/node";
import { add, paint, isDirty, close } from "../void2d/scene";
import { frameEnd } from "../void2d/draw";
import { addFont, addFallbackFont, fontFace, FontId } from "../void2d/font";
import { textLayout } from "../void2d/render";
import { glyphIndex } from "../void2d/face";
import { rgba } from "../void2d/types";

const CJK: string = "tests/fonts/NotoSansSC-subset.ttf";
const HANZI: int32 = 0x4F60;

function frame(s: Scene2D): void {
	s.paint(400.0, 100.0, 1.0);
	frameEnd();
	s.clearChanges();
	s.retryRefused();
}

function primary(): FontId {
	const added = addFont("assets/font.ttf");
	if (added.ok) { return added.value; }
	console.log(`fontArrivalCheck: the primary font did not load (${added.error.toString()})`);
	unreachable;
}

function facesHanzi(label: NodeRef): boolean {
	const glyphs = label.textLayout().glyphs;
	return (glyphs.length as int32) == 1 && glyphIndex(glyphs[0].face, HANZI) != 0;
}

test "a font that arrives after a clean frame dirties the scene and lays its text out again" {
	const font = primary();
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	defer s.close();
	const label = s.label("你", 13.0, rgba(1.0, 1.0, 1.0, 1.0)).setFont(font);
	s.add(label);
	frame(s);
	frame(s);
	assert !s.isDirty() && !facesHanzi(label);
	addFallbackFont(font, CJK);
	assert s.isDirty();
	frame(s);
	assert facesHanzi(label);
	assert !s.isDirty();
}

test "text measured before any frame sees a font that arrived since it was last measured" {
	const font = primary();
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	defer s.close();
	const label = s.label("你", 13.0, rgba(1.0, 1.0, 1.0, 1.0)).setFont(font);
	assert !facesHanzi(label);
	addFallbackFont(font, CJK);
	assert facesHanzi(label);
}
