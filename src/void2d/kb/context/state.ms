import { KbBreakState, kbBreakBegin, KB_JAPANESE_LINE_BREAK_STYLE_NORMAL } from "../break";
import { KbFeatureOverride, KbShapeConfig } from "../config";
import { KbFont } from "../font";
import { KbGlyphStorage, KB_GLYPH_SENTINEL } from "../glyph";

export const MAX_SIMULTANEOUS_FEATURES: int32 = 32;

export enum KbContextFlag {
	ManualSegmentation,
	StartOfManualRun,
	UseManualBreakInfo,
	FeatureOverridesDirty,
}

export struct KbInputCodepoint {
	fontPlusOne: int32;
	overrides: int32;
	overrideCount: int32;
	codepoint: int32;
	userId: int32;
	breakFlags: uint32;
	script: uint32;
	direction: uint32;
	paragraphDirection: uint32;
}

export class KbContextFont {
	font: KbFont;
	serial: int32;
	variationVector: float32[] = [];
	normalized: int32[] | null = null;

	constructor(font: KbFont, serial: int32) {
		this.font = font;
		this.serial = serial;
	}
}

export class KbExistingShapeConfig {
	serial: int32;
	vector: float32[];
	script: uint32;
	language: uint32;
	config: KbShapeConfig;

	constructor(
		serial: int32,
		vector: float32[],
		script: uint32,
		language: uint32,
		config: KbShapeConfig,
	) {
		this.serial = serial;
		this.vector = vector;
		this.script = script;
		this.language = language;
		this.config = config;
	}
}

struct KbExistingGlyphConfig {
	uid: uint32;
	overrides: KbFeatureOverride[];
	configPlusOne: int32;
}

export struct KbRunAttributes {
	fontPlusOne: int32;
	script: uint32;
	direction: uint32;
	paragraphDirection: uint32;
}

export function noRunAttributes(): KbRunAttributes {
	return { fontPlusOne: 0, script: 0, direction: 0, paragraphDirection: 0 };
}

export class KbGlyphIterator {
	storage: KbGlyphStorage;
	current: int32;

	constructor(storage: KbGlyphStorage) {
		this.storage = storage;
		this.current = storage.glyphs[KB_GLYPH_SENTINEL].next;
	}
}

export class KbRun {
	font: KbFont;
	script: uint32 = 0;
	paragraphDirection: uint32 = 0;
	direction: uint32 = 0;
	flags: uint32 = 0;
	glyphs: KbGlyphIterator;
	config: KbShapeConfig | null = null;

	constructor(font: KbFont, glyphs: KbGlyphIterator) {
		this.font = font;
		this.glyphs = glyphs;
	}
}

// kbts_shape_context with the input codepoints in one flat array instead of the C's power-of-two
// blocks, whose iterator stays valid past a text of exactly 128, 256, ... codepoints and so drops
// the terminating line-break run.
export class KbShapeContext {
	fonts: KbContextFont[] = [];
	input: KbInputCodepoint[] = [];
	inputCount: int32 = 0;
	lastGraphemeBreak: int32 = -1;
	lastGraphemeBreakIndex: int32 = 0;
	lastLineBreakIndex: int32 = 0;
	breakStartIndex: int32 = 0;
	storage: KbGlyphStorage = new KbGlyphStorage();
	flags: BitSet<KbContextFlag> = 0 as BitSet<KbContextFlag>;
	manualRunDirection: uint32 = 0;
	manualRunScript: uint32 = 0;
	hoisted: KbFeatureOverride[][] = [];
	currentFeatureOverrides: int32 = -1;
	currentFeatureOverrideCount: int32 = 0;
	paragraphDirection: uint32 = 0;
	language: uint32 = 0;
	run: KbRunAttributes = noRunAttributes();
	runStarted: boolean = false;
	runNext: int32 = 0;
	runEnd: int32 = 0;
	doneShapingRuns: boolean = false;
	shapeConfigs: KbExistingShapeConfig[] = [];
	glyphConfigs: KbExistingGlyphConfig[] = [];
	scratchFeatureOverrides: KbFeatureOverride[] = [];
	breakState: KbBreakState = kbBreakBegin(
		0,
		KB_JAPANESE_LINE_BREAK_STYLE_NORMAL,
		0,
	);
}

export function zeroInput(): KbInputCodepoint {
	return {
		fontPlusOne: 0,
		overrides: -1,
		overrideCount: 0,
		codepoint: 0,
		userId: 0,
		breakFlags: 0,
		script: 0,
		direction: 0,
		paragraphDirection: 0,
	};
}

export function ensureInput(ctx: KbShapeContext, index: int32): void {
	while ((ctx.input.length as int32) <= index) {
		ctx.input.push(zeroInput());
	}
}
