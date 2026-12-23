import { FontInfo, findTable, getFontOffsetForIndex, initFont } from "../../trueType";
import { fontOver, layoutOf } from "../../trueType/fontInfo";
import { sfntSourceRead, sfntSourceSize } from "../../sfntSource";
import {
	FACE_NOT_A_FONT,
	FACE_UNREADABLE,
	FaceBytes,
	GlyphFace,
	blankInfo,
	state,
} from "../state";
import { findKernLookups } from "../gpos";
import { PlatformHandle } from "../platformHandle";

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

function readWholeFile(path: string): uint8[] | null {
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

export function void2dGlyphFaceLoad(path: string, index: int32): int32 {
	const bytes = readWholeFile(path);
	if (bytes == null) {
		console.error(`void2d: cannot read font file ${path}`);
		return FACE_UNREADABLE;
	}
	const holder = new FaceBytes(bytes);
	const face = new GlyphFace(holder, blankInfo(holder.data));
	const offset = getFontOffsetForIndex(holder.data, index);
	let colourHandle: int32 = -1;
	let colourStatus: int32 = 1;
	let colourGlyphs: int32 = 0;
	let colourHead: int32 = 0;
	let colourHhea: int32 = 0;
	let colourHmtx: int32 = 0;
	when (voidColourEmoji) {
		if (offset >= 0) {
			const opened = colourOpen(holder.data, offset);
			colourStatus = opened.status;
			colourGlyphs = opened.numGlyphs;
			colourHead = opened.head;
			colourHhea = opened.hhea;
			colourHmtx = opened.hmtx;
			colourHandle = colourRegister(opened.face);
		}
	}
	let found: FontInfo | null =
		offset >= 0 ? initFont(holder.data, offset) : null;
	let colourOnly: boolean = false;
	let glyphCount: int32 = 0;
	let outlines: boolean = found != null;
	when (voidColourEmoji) {
		if (colourStatus == COLOUR_OK) {
			glyphCount = colourGlyphs;
			if (!outlines) {
				found = colourInfo(
					holder.data,
					offset,
					colourHead,
					colourHhea,
					colourHmtx,
				);
				colourOnly = true;
				outlines = true;
			}
		} else if (colourStatus != COLOUR_NONE) {
			console.error(
				`void2d: ${path}: colour tables refused: ${colourFaceReason()}`,
			);
			if (!outlines) {
				return colourStatus == COLOUR_NO_MEMORY
					? FACE_NO_MEMORY
					: FACE_BAD_COLOUR;
			}
		}
	}
	let platform: PlatformHandle | null = null;
	when (c && (macos || ios || emcc)) {
		if (!outlines && offset >= 0) {
			const table = platformInfo(holder.data, offset);
			if (table != null) {
				found = fontOver(holder.data, table.layout);
				glyphCount = table.glyphCount;
				const name = postScriptName(holder.data, offset);
				if (name != "") {
					platform = platformOpen(
						path,
						holder.data,
						name,
						glyphCount,
						table.unitsPerEm,
					);
				}
				if (platform == null) {
					console.error(
						`void2d: ${path} has no outlines Void reads and the OS does not open face ${index}`,
					);
				}
				outlines = platform != null;
			}
		}
	}
	when (voidCff) {
	} else {
		if (
			!outlines &&
			offset >= 0 &&
			findTable(holder.data, offset, "glyf") == 0 &&
			findTable(holder.data, offset, "CFF ") != 0
		) {
			console.error(
				`void2d: ${path} has CFF outlines, which need the CFF module (-d:voidCff); the font is refused`,
			);
			return FACE_NOT_A_FONT;
		}
	}
	if (!outlines || found == null) {
		console.error(`void2d: ${path} is not a font stb_truetype can read`);
		return FACE_NOT_A_FONT;
	}
	face.layout = layoutOf(found);
	face.colourOnly = colourOnly;
	face.platform = platform;
	face.glyphCount = glyphCount;
	face.kernLookups = findKernLookups(found);
	face.colourHandle = colourHandle;
	state.faces.push(face);
	return (state.faces.length as int32) - 1;
}

when (emcc || js) {
	export function void2dGlyphFaceBrowser(style: string, family: string): int32 {
		const platform = browserOpen(style, family);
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
		face.glyphCount = 0x110000;
		state.faces.push(face);
		return (state.faces.length as int32) - 1;
	}
}
