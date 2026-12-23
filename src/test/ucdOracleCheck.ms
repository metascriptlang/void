import { readFile } from "std/fs";
import {
	ClusterBreak,
	ConjunctBreak,
	GraphemeCursor,
	graphemeProperty,
	startGraphemes,
	breaksBefore,
} from "../void2d/grapheme";
import { lineBreaks } from "../void2d/lineBreak";
import { WordSegment, wordSegments } from "../void2d/wordBreak";

const GRAPHEME_ROWS: string = "tests/oracle/ucd/GraphemeBreakTest-18.0.0.txt";
const LINE_ROWS: string = "tests/oracle/ucd/LineBreakTest-18.0.0.txt";
const WORD_ROWS: string = "tests/oracle/ucd/WordBreakTest-18.0.0.txt";
const EMOJI_PRESENTATION_RANGES: string = "tests/oracle/ucd/EmojiPresentation-18.0.0.txt";
const BREAK: string = "÷";
const SHOWN_FAILURES: int32 = 8;

struct Row {
	codepoints: Vec<int32>;
	breaks: Vec<boolean>;
}

function hexValue(text: string): int32 {
	let value: int32 = 0;
	for (let i = 0; i < (text.byteLength as int32); i++) {
		value = value * 16 + "0123456789ABCDEF".indexOf(text.byteSlice(i, i + 1));
	}
	return value;
}

function parseRow(line: string): Row {
	const tokens = line.split(" ");
	let codepoints: Vec<int32> = new Array(0);
	let breaks: Vec<boolean> = new Array(0);
	for (let i = 1; i < (tokens.length as int32); i += 2) {
		breaks.push(tokens[i - 1].equals(BREAK));
		codepoints.push(hexValue(tokens[i]));
	}
	return { codepoints: codepoints, breaks: breaks };
}

function rows(path: string): Vec<Row> {
	let out: Vec<Row> = new Array(0);
	const text = readFile(path);
	if (!text.ok) {
		console.log(`ucd oracle: cannot read ${path}`);
		return out;
	}
	for (const line of text.value.split("\n")) {
		if (line.byteLength == 0 || line.startsWith("#")) { continue; }
		out.push(parseRow(line));
	}
	return out;
}

function graphemesAgree(row: Row): boolean {
	let cursor: GraphemeCursor = startGraphemes();
	for (let i = 0; i < (row.codepoints.length as int32); i++) {
		if (breaksBefore(cursor, row.codepoints[i]) != row.breaks[i]) { return false; }
	}
	return true;
}

function lineBreaksDisagree(row: Row): int32 {
	const ours = lineBreaks(row.codepoints);
	let disagree: int32 = 0;
	for (let i = 1; i < (row.codepoints.length as int32); i++) {
		if (ours[i] != row.breaks[i]) { disagree = disagree + 1; }
	}
	return disagree;
}

function wordsAgree(row: Row): boolean {
	let ours: Vec<boolean> = new Array(0);
	const found: Vec<WordSegment> = wordSegments(row.codepoints);
	for (const w of found) {
		for (let i = w.start; i < w.end; i++) { ours.push(i == w.start); }
	}
	return ours == row.breaks;
}

function described(row: Row): string {
	let out: string = "";
	for (let i = 0; i < (row.codepoints.length as int32); i++) {
		out += `${row.breaks[i] ? BREAK : "x"} ${row.codepoints[i].toString(16)} `;
	}
	return out;
}

test "the property table agrees with the UCD on one codepoint of every class" {
	assert graphemeProperty(0x0D).cluster == ClusterBreak.CR;
	assert graphemeProperty(0x0A).cluster == ClusterBreak.LF;
	assert graphemeProperty(0x7F).cluster == ClusterBreak.Control;
	assert graphemeProperty(0x0300).cluster == ClusterBreak.Extend;
	assert graphemeProperty(0x200D).cluster == ClusterBreak.ZWJ;
	assert graphemeProperty(0x1F1E6).cluster == ClusterBreak.RegionalIndicator;
	assert graphemeProperty(0x0600).cluster == ClusterBreak.Prepend;
	assert graphemeProperty(0x0903).cluster == ClusterBreak.SpacingMark;
	assert graphemeProperty(0x1100).cluster == ClusterBreak.L;
	assert graphemeProperty(0x1160).cluster == ClusterBreak.V;
	assert graphemeProperty(0x11A8).cluster == ClusterBreak.T;
	assert graphemeProperty(0xAC00).cluster == ClusterBreak.LV;
	assert graphemeProperty(0xAC01).cluster == ClusterBreak.LVT;
	assert graphemeProperty(0x41).cluster == ClusterBreak.Other;
	assert graphemeProperty(0x00A9).pictographic && !graphemeProperty(0x41).pictographic;
	assert graphemeProperty(0x094D).conjunct == ConjunctBreak.Linker;
	assert graphemeProperty(0x0915).conjunct == ConjunctBreak.Consonant;
	assert graphemeProperty(0x0300).conjunct == ConjunctBreak.Extend;
}

test "grapheme boundaries agree with every row of the UCD's GraphemeBreakTest" {
	const all = rows(GRAPHEME_ROWS);
	let agreed: int32 = 0;
	let shown: int32 = 0;
	for (const row of all) {
		if (graphemesAgree(row)) {
			agreed = agreed + 1;
		} else if (shown < SHOWN_FAILURES) {
			shown = shown + 1;
			console.log(`ucd oracle: grapheme row disagrees: ${described(row)}`);
		}
	}
	console.log(`ucd oracle: GraphemeBreakTest ${agreed}/${all.length} rows agree`);
	assert (all.length as int32) > 0 && agreed == (all.length as int32);
}

test "line breaks agree with every row of the UCD's LineBreakTest" {
	const all = rows(LINE_ROWS);
	let agreed: int32 = 0;
	let positions: int32 = 0;
	let wrong: int32 = 0;
	let shown: int32 = 0;
	for (const row of all) {
		const disagree: int32 = lineBreaksDisagree(row);
		if (disagree == 0) {
			agreed = agreed + 1;
		} else if (shown < SHOWN_FAILURES) {
			shown = shown + 1;
			console.log(`ucd oracle: line row disagrees: ${described(row)}`);
		}
		wrong = wrong + disagree;
		positions = positions + (row.codepoints.length as int32) - 1;
	}
	console.log(
		`ucd oracle: LineBreakTest ${agreed}/${all.length} rows and ` +
		`${positions - wrong}/${positions} positions agree`,
	);
	assert (all.length as int32) > 0 && agreed == (all.length as int32);
}

test "word boundaries agree with every row of the UCD's WordBreakTest" {
	const all = rows(WORD_ROWS);
	let agreed: int32 = 0;
	let shown: int32 = 0;
	for (const row of all) {
		if (wordsAgree(row)) {
			agreed = agreed + 1;
		} else if (shown < SHOWN_FAILURES) {
			shown = shown + 1;
			console.log(`ucd oracle: word row disagrees: ${described(row)}`);
		}
	}
	console.log(`ucd oracle: WordBreakTest ${agreed}/${all.length} rows agree`);
	assert (all.length as int32) > 0 && agreed == (all.length as int32);
}

// One letter for each codepoint: w in a word, a dot outside one, and a bar where a segment starts.
function shape(codepoints: Readonly<Span<int32>>): string {
	let out: string = "";
	for (const w of wordSegments(codepoints)) {
		out += "|";
		for (let i = w.start; i < w.end; i++) { out += w.wordLike ? "w" : "."; }
	}
	return out;
}

function latin(text: string): Vec<int32> {
	let out: Vec<int32> = new Array(0);
	for (let i = 0; i < (text.byteLength as int32); i++) { out.push(text.byteAt(i) as int32); }
	return out;
}

test "a segment is a word as Intl.Segmenter's isWordLike says it" {
	assert shape(latin("can't stop, 3.14 ")) == "|wwwww|.|wwww|.|.|wwww|.", shape(latin("can't stop, 3.14 "));
	assert shape(latin("a_b __ _ $5")) == "|www|.|ww|.|.|.|.|w", shape(latin("a_b __ _ $5"));
	assert shape([0x4E2D, 0x6587, 0x3002]) == "|w|w|.", shape([0x4E2D, 0x6587, 0x3002]);
	assert shape([0x3072, 0x3063, 0x30AB, 0x30CA, 0x21]) == "|w|w|ww|.";
	assert shape([0x1F600, 0x20, 0x05D0, 0x0E2A, 0x0E04]) == "|.|.|w|w|w";
	assert shape([]) == "";
}

test "Emoji_Presentation is set on the sampled codepoints and clear on their neighbours" {
	assert graphemeProperty(0x1F600).emojiPresentation;
	assert graphemeProperty(0x231A).emojiPresentation;
	assert !graphemeProperty(0x2764).emojiPresentation;
	assert !graphemeProperty(0x23).emojiPresentation;
	assert !graphemeProperty(0x41).emojiPresentation;
	assert !graphemeProperty(0xAC00).emojiPresentation;
	assert graphemeProperty(0x2764).pictographic;
}

test "Emoji_Presentation agrees with every range of emoji-data.txt at both ends" {
	const text = readFile(EMOJI_PRESENTATION_RANGES);
	assert text.ok;
	let spans: int32 = 0;
	let wrong: int32 = 0;
	for (const line of text.value.split("\n")) {
		if (line.byteLength == 0 || line.startsWith("#")) { continue; }
		const ends = line.split(" ");
		const first: int32 = hexValue(ends[0]);
		const last: int32 = hexValue(ends[1].trim());
		spans = spans + 1;
		if (!graphemeProperty(first).emojiPresentation) { wrong = wrong + 1; }
		if (!graphemeProperty(last).emojiPresentation) { wrong = wrong + 1; }
		if (graphemeProperty(first - 1).emojiPresentation) { wrong = wrong + 1; }
		if (graphemeProperty(last + 1).emojiPresentation) { wrong = wrong + 1; }
	}
	console.log(`ucd oracle: Emoji_Presentation ${spans} ranges, ${wrong} wrong ends`);
	assert spans > 0 && wrong == 0;
}
