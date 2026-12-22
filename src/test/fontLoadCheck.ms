import { Scene2D, NodeRef, setFont } from "../void2d/node";
import { add, paint, isDirty, close } from "../void2d/scene";
import { frameEnd } from "../void2d/draw";
import {
	DEFAULT_FONT, FontStyle, SizeAdjust, fontFace, registerFace, resolveFont,
} from "../void2d/font";
import { loadFont, releaseFont } from "../void2d/fontLoad";
import { textLayout } from "../void2d/render";
import { LoadEntry, LoadGroup, LoadState } from "../loader/load";
import { rgba } from "../void2d/types";
import { isFile, readFileBytes, remove, writeFileBytes } from "std/fs";

const OTHER: string = "tests/fonts/cascadiaSubset.ttf";

async function settled(entry: LoadEntry): Promise<void> {
	try { await entry.loaded; } catch (e) {}
}

function frame(s: Scene2D): void {
	s.paint(400.0, 100.0, 1.0);
	frameEnd();
	s.clearChanges();
	s.retryRefused();
}

function faceOf(label: NodeRef): int32 { return label.textLayout().glyphs[0].face; }

test "a label takes a font still loading, draws in the default font, and changes when it arrives" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	defer s.close();
	const entry = loadFont(OTHER);
	const label = s.label("A", 13.0, rgba(1.0, 1.0, 1.0, 1.0)).setFont(entry.font);
	s.add(label);
	frame(s);
	assert entry.state == LoadState.Pending && faceOf(label) == fontFace(DEFAULT_FONT);
	assert !s.isDirty();
	await settled(entry);
	assert entry.state == LoadState.Ready && s.isDirty();
	frame(s);
	assert faceOf(label) == fontFace(entry.font) && faceOf(label) != fontFace(DEFAULT_FONT);
	releaseFont(entry);
}

test "one URL is one font, still loaded after its last holder let go" {
	const first = loadFont(OTHER);
	const second = loadFont(OTHER);
	assert first === second && first.state == LoadState.Ready;
	releaseFont(first);
	releaseFont(second);
	assert loadFont(OTHER) === first;
	releaseFont(first);
}

test "a loaded font's URL is the path its family is registered under" {
	const entry = loadFont(OTHER);
	await settled(entry);
	registerFace(entry.url, "Cascadia", 400, FontStyle.Normal);
	const named = resolveFont({
		family: "Cascadia", weight: 400, style: FontStyle.Normal, features: [], fallbacks: [],
		sizeAdjust: SizeAdjust.None,
	});
	assert named.ok;
	if (named.ok) { assert fontFace(named.value) == fontFace(entry.font); }
	releaseFont(entry);
}

test "a missing font fails its group by name, keeps the default font, and a later load fills the same id" {
	const url = "tests/fonts/fontLoadCheck.tmp.ttf";
	if (isFile(url)) { assert remove(url).ok; }
	const group = new LoadGroup("fonts");
	const missing = loadFont(url);
	group.add(missing);
	await settled(group);
	assert group.state == LoadState.Failed && group.error.includes(url);
	assert fontFace(missing.font) == fontFace(DEFAULT_FONT);
	const bytes = readFileBytes("tests/fonts/cascadiaSubset.ttf");
	assert bytes.ok;
	if (bytes.ok) { assert writeFileBytes(url, bytes.value).ok; }
	const again = loadFont(url);
	await settled(again);
	assert again.state == LoadState.Ready && again.font == missing.font;
	assert fontFace(again.font) != fontFace(DEFAULT_FONT);
	releaseFont(again);
	group.letGo();
	assert remove(url).ok;
}

test "a file that is no font is a named failure" {
	const entry = loadFont("tests/fixtures/png/alpha2x2.png");
	await settled(entry);
	assert entry.state == LoadState.Failed && entry.error.includes("not a font");
	assert fontFace(entry.font) == fontFace(DEFAULT_FONT);
	releaseFont(entry);
}
