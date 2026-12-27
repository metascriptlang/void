import { findTable, getFontOffsetForIndex, initFont } from "../../trueType";
import { layoutOf } from "../../trueType/fontInfo";
import { fontBytesHeld } from "../../fontBytes";
import { sfntSourceRead, sfntSourceSize } from "../../sfntSource";
import {
	FACE_NOT_A_FONT,
	FACE_UNREADABLE,
	FaceBytes,
	GlyphFace,
	addFace,
	blankInfo,
} from "../state";
import { findKernLookups } from "../gpos";

when (voidColourEmoji) {
	import { colourInfo, colourOpen, colourRegister } from "../colour/faces";
	import {
		COLOUR_NONE,
		COLOUR_NO_MEMORY,
		COLOUR_OK,
		colourFaceReason,
	} from "../../colourEmoji/colourFace";
	import { FACE_BAD_COLOUR, FACE_NO_MEMORY } from "../state";
}

when (c && (macos || ios || emcc)) {
	import { platformInfo, platformOpen, postScriptName } from "../platform";
}

when (emcc || js) {
	import { browserOpen } from "../platform";
}

function wholeFont(path: string): uint8[] | null {
	const held = fontBytesHeld(path);
	if (held != null) {
		return held;
	}
	const size = sfntSourceSize(path);
	if (size <= 0) {
		return null;
	}
	const bytes: uint8[] = new Array<uint8>(size as int32);
	if (!sfntSourceRead(path, 0, bytes)) {
		return null;
	}
	return bytes;
}

when (voidColourEmoji) {
	function readColour(
		this face: GlyphFace,
		path: string,
		offset: int32,
		outlines: boolean,
	): Result<void, int32> {
		const opened = colourOpen(face.bytes.data, offset);
		face.colourHandle = colourRegister(opened.face);
		if (opened.status == COLOUR_OK) {
			face.glyphCount = opened.numGlyphs;
			if (!outlines) {
				face.layout = layoutOf(colourInfo(
					face.bytes.data,
					offset,
					opened.head,
					opened.hhea,
					opened.hmtx,
				));
				face.colourOnly = true;
			}
			return Result.ok(null);
		}
		if (opened.status == COLOUR_NONE) {
			return Result.ok(null);
		}
		console.error(
			`void2d: ${path}: colour tables refused: ${colourFaceReason()}`,
		);
		if (outlines) {
			return Result.ok(null);
		}
		return Result.err(
			opened.status == COLOUR_NO_MEMORY ? FACE_NO_MEMORY : FACE_BAD_COLOUR,
		);
	}
}

when (c && (macos || ios || emcc)) {
	function openInSystem(
		this face: GlyphFace,
		path: string,
		index: int32,
		offset: int32,
	): boolean {
		const data = face.bytes.data;
		const table = platformInfo(data, offset);
		if (table == null) {
			return false;
		}
		face.layout = table.layout;
		face.glyphCount = table.glyphCount;
		const name = postScriptName(data, offset);
		if (name != null) {
			face.platform = platformOpen(
				path,
				data,
				name,
				table.glyphCount,
				table.unitsPerEm,
			);
		}
		if (face.platform == null) {
			console.error(
				`void2d: ${path} has no outlines Void reads ` +
					`and the OS does not open face ${index}`,
			);
			return false;
		}
		return true;
	}
}

when (!voidCff) {
	function holdsCff(data: Readonly<Span<uint8>>, offset: int32): boolean {
		return findTable(data, offset, "glyf") == 0 && findTable(data, offset, "CFF ") != 0;
	}
}

export function void2dGlyphFaceLoad(path: string, index: int32): int32 {
	const bytes = wholeFont(path);
	if (bytes == null) {
		console.error(`void2d: cannot read font file ${path}`);
		return FACE_UNREADABLE;
	}
	const holder = new FaceBytes(bytes);
	const face = new GlyphFace(holder, blankInfo(holder.data));
	const offset = getFontOffsetForIndex(holder.data, index);
	const found = offset >= 0 ? initFont(holder.data, offset) : null;
	let drawable: boolean = found != null;
	if (found != null) {
		face.layout = layoutOf(found);
	}
	when (voidColourEmoji) {
		if (offset >= 0) {
			const colour = face.readColour(path, offset, drawable);
			if (!colour.ok) {
				return colour.error;
			}
			drawable = drawable || face.colourOnly;
		}
	}
	when (c && (macos || ios || emcc)) {
		if (!drawable && offset >= 0) {
			drawable = face.openInSystem(path, index, offset);
		}
	}
	when (!voidCff) {
		if (!drawable && offset >= 0 && holdsCff(holder.data, offset)) {
			console.error(
				`void2d: ${path} has CFF outlines, which need the CFF module ` +
					`(-d:voidCff); the font is refused`,
			);
			return FACE_NOT_A_FONT;
		}
	}
	if (!drawable) {
		console.error(`void2d: ${path} is not a font stb_truetype can read`);
		return FACE_NOT_A_FONT;
	}
	face.kernLookups = findKernLookups(face.info);
	return addFace(face);
}

when (emcc || js) {
	export function void2dGlyphFaceBrowser(
		style: string,
		family: string,
		inColour: boolean = false,
	): int32 {
		const platform = browserOpen(style, family, inColour);
		if (platform == null) {
			console.error(
				`void2d: the browser gives no 2D canvas for ${style} ${family}`,
			);
			return FACE_NOT_A_FONT;
		}
		const holder = new FaceBytes([]);
		const face = new GlyphFace(holder, blankInfo(holder.data));
		face.platform = platform;
		face.browser = true;
		face.browserEmoji = inColour;
		face.glyphCount = 0x110000;
		return addFace(face);
	}
}
