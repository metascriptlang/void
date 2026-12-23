// What each bench draws, with the counts its rows are read against and what its frames change.

import { Texture } from "../../gpu/texture";
import { makeImage, makeView } from "../../host/gpu";
import { loadImageFile } from "../../assets/imageFile";
import { NodeRef, Scene2D } from "../../void2d/node";
import { add } from "../../void2d/scene";
import { rgba, tile } from "../../void2d/types";
import { editorChromeLabels, maskRows } from "./chrome";
import { CODE_LINES, codeBlock, emojiBlock, outlinedBlock } from "./codeBlock";
import { LabelEdit, blinkingEditor, editorLabel, typedEditor } from "./editor";

export enum BenchKind {
	Ui,
	Sprites,
	Text,
	Editor,
	Scroll,
	TextEmoji,
	TextSdf,
	TextOutline,
	EditorTyping,
	EditorBlink,
	EditorChrome,
	MaskRows,
}

export const SWEEP_FRAMES: int32 = 64;

const WARMUP_FRAMES: int32 = 20;
const COLUMNS: int32 = 100;
const ROWS: int32 = 100;
const CELL_W: float32 = 12.8;
const CELL_H: float32 = 7.2;

export interface Bench {
	scene: Scene2D;
	name: string;
	nodes: int32;
	// Cards and sprites draw through the dynamic batcher and own no GPU buffer; only the Labels do.
	// Apart from `nodes`, this count makes `buffersAlive` readable as "labels that actually drew".
	retained: int32;
	warmupFrames: int32;
	// The warm-up zooms it, and turns it after that when `turns`.
	swept: NodeRef | null;
	turns: boolean;
	scrolled: NodeRef | null;
	edit: LabelEdit | null;
}

function benchOf(scene: Scene2D, name: string, nodes: int32, retained: int32): Bench {
	return {
		scene,
		name,
		nodes,
		retained,
		warmupFrames: WARMUP_FRAMES,
		swept: null,
		turns: false,
		scrolled: null,
		edit: null,
	};
}

function cards(s: Scene2D): Bench {
	for (let row = 0; row < ROWS; row++) {
		for (let column = 0; column < COLUMNS; column++) {
			const card = s.rect(CELL_W - 1.0, CELL_H - 1.0, rgba(0.2, 0.3, 0.5, 1.0))
				.at((column as float32) * CELL_W, (row as float32) * CELL_H);
			const name = String(row * COLUMNS + column);
			card.addChild(s.label(name, 6.0, rgba(1.0, 1.0, 1.0, 1.0)));
			s.add(card);
		}
	}
	return benchOf(s, "ui", ROWS * COLUMNS * 2, ROWS * COLUMNS);
}

function sprites(s: Scene2D): Bench {
	const sheet = loadImageFile("assets/test.png");
	const image =
		makeImage(sheet.pixels as Readonly<Span<uint32>>, sheet.width, sheet.height);
	const view = Texture.adopt(image, makeView(image), sheet.width, sheet.height);
	for (let row = 0; row < ROWS; row++) {
		for (let column = 0; column < COLUMNS; column++) {
			s.add(s.sprite(tile(view, CELL_W - 1.0, CELL_H - 1.0))
				.at((column as float32) * CELL_W, (row as float32) * CELL_H));
		}
	}
	return benchOf(s, "sprites", ROWS * COLUMNS, 0);
}

function text(s: Scene2D, name: string, swept: NodeRef): Bench {
	return {
		...benchOf(s, name, CODE_LINES + 1, CODE_LINES),
		warmupFrames: SWEEP_FRAMES + WARMUP_FRAMES,
		swept,
	};
}

function turnedText(s: Scene2D): Bench {
	return {
		...text(s, "textSdf", codeBlock(s)),
		warmupFrames: 2 * SWEEP_FRAMES + WARMUP_FRAMES,
		turns: true,
	};
}

function editor(s: Scene2D): Bench {
	s.add(editorLabel(s));
	return benchOf(s, "editor", 1, 1);
}

function scroll(s: Scene2D): Bench {
	const scrolled = s.mask(1264.0, 704.0).at(8.0, 8.0);
	scrolled.addChild(editorLabel(s));
	s.add(scrolled);
	return { ...benchOf(s, "scroll", 2, 1), scrolled };
}

function edited(s: Scene2D, name: string, edit: LabelEdit): Bench {
	return { ...benchOf(s, name, 1, 1), edit };
}

function masked(s: Scene2D, name: string, labels: int32): Bench {
	return benchOf(s, name, s.nodeCount() - 1, labels);
}

export function benchFor(kind: BenchKind, s: Scene2D): Bench {
	return match (kind) {
		BenchKind.Ui => cards(s),
		BenchKind.Sprites => sprites(s),
		BenchKind.Text => text(s, "text", codeBlock(s)),
		BenchKind.Editor => editor(s),
		BenchKind.Scroll => scroll(s),
		BenchKind.TextEmoji => text(s, "textEmoji", emojiBlock(s)),
		BenchKind.TextSdf => turnedText(s),
		BenchKind.TextOutline => text(s, "textOutline", outlinedBlock(s)),
		BenchKind.EditorTyping => edited(s, "editorTyping", typedEditor(s)),
		BenchKind.EditorBlink => edited(s, "editorBlink", blinkingEditor(s)),
		BenchKind.EditorChrome => masked(s, "editorChrome", editorChromeLabels(s)),
		BenchKind.MaskRows => masked(s, "maskRows", maskRows(s)),
	};
}
