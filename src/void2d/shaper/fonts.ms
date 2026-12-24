import { FaceBytes } from "../glyph";
import { KbShapeContext, kbShapePushFont } from "../kb/context";
import { KbFont, kbFontFromMemory, kbFontIsValid } from "../kb/font";

when (c && (macos || ios)) {
	import { platformInfo, platformOpen, postScriptName } from "../glyph/platform";
	import { getFontOffsetForIndex } from "../trueType";
	import { findTable } from "../trueType/fontInfo";
}

export class ShapeFont {
	readonly bytes: FaceBytes;
	readonly font: KbFont;
	context: KbShapeContext;
	platform: Ptr<void> | null = null;

	constructor(bytes: FaceBytes, font: KbFont) {
		this.bytes = bytes;
		this.font = font;
		this.context = freshContext(font);
	}

	renewContext(): void { this.context = freshContext(this.font); }
}

function freshContext(font: KbFont): KbShapeContext {
	const context = new KbShapeContext();
	kbShapePushFont(context, font, []);
	return context;
}

let fonts: ShapeFont[] = [];
let refusedBytes: FaceBytes[] = [];

function morxPlatform(bytes: FaceBytes): Ptr<void> | null {
	when (c && (macos || ios)) {
		const data = bytes.data;
		const start: int32 = getFontOffsetForIndex(data, 0);
		if (start < 0 || findTable(data, start, "morx") == 0 ||
			findTable(data, start, "GSUB") != 0) {
			return null;
		}
		const table = platformInfo(data, start);
		const name: string | null = postScriptName(data, start);
		if (table == null || name == null) { return null; }
		return platformOpen(null, data, name, table.glyphCount, table.unitsPerEm);
	} else {
		return null;
	}
}

export function shapeFontFor(bytes: FaceBytes): ShapeFont | null {
	for (const entry of fonts) {
		if (entry.bytes === bytes) { return entry; }
	}
	for (const refused of refusedBytes) {
		if (refused === bytes) { return null; }
	}
	const font = kbFontFromMemory(bytes.data[0..bytes.data.length], 0);
	if (!kbFontIsValid(font)) {
		refusedBytes.push(bytes);
		return null;
	}
	const entry = new ShapeFont(bytes, font);
	entry.platform = morxPlatform(bytes);
	fonts.push(entry);
	return entry;
}
