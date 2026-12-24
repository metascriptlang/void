import { MAX_IMAGE_SIDE, floatSizeProblem, isExr } from "./imageTypes";
import { int32At, lengthAt, spells } from "./littleEndian";
import { EXR_SAMPLES, ExrSample } from "./exrChunk";

const TILED: int32 = 0x02;
const DEEP: int32 = 0x08;
const MULTI_PART: int32 = 0x10;
const HEADER_AT: int32 = 8;
const LONGEST_NAME: int32 = 255;

export enum Compression { None, Rle, Zips, Zip, Piz, Pxr24, B44, B44a, Dwaa, Dwab }

const COMPRESSIONS: readonly Compression[] = [
	Compression.None, Compression.Rle, Compression.Zips, Compression.Zip, Compression.Piz, Compression.Pxr24,
	Compression.B44, Compression.B44a, Compression.Dwaa, Compression.Dwab,
];

export function linesEach(compression: Compression): int32 {
	return match (compression) {
		Compression.None | Compression.Rle | Compression.Zips => 1,
		Compression.Zip | Compression.Pxr24 => 16,
		Compression.Piz | Compression.B44 | Compression.B44a | Compression.Dwaa => 32,
		Compression.Dwab => 256,
	};
}

export struct Channel {
	name: string;
	sample: ExrSample;
	linear: boolean;
	acrossEvery: int32;
	downEvery: int32;
	// Which of a texel's four halves it is, or -1 for one that is not drawn.
	slot: int32;
}

export struct ExrHeader {
	width: int32;
	height: int32;
	top: int32;
	channels: Vec<Channel>;
	compression: Compression;
	// 0 by 0 for a file in scanlines.
	tileWidth: int32;
	tileHeight: int32;
	severalParts: boolean;
	// Red, green and blue are luminance and two chroma differences until the end.
	chroma: boolean;
	grey: boolean;
	chunks: int32;
	table: int32;
}

struct Name {
	text: string;
	end: int32;
}

// A name up to its 0 byte, or null when it does not end by `limit`.
function nameAt(bytes: Readonly<Span<uint8>>, at: int32, limit: int32): Name | null {
	let text = "";
	for (let i: int32 = at; i < limit && i - at <= LONGEST_NAME; i++) {
		if (bytes[i] == 0) { return { text: text, end: i + 1 }; }
		text += String.fromCharCode(bytes[i] as int32);
	}
	return null;
}

const CUT_HEADER = "its header is broken or cut short";

function channelsIn(bytes: Readonly<Span<uint8>>, from: int32, end: int32): Vec<Channel> | null {
	let channels: Vec<Channel> = [];
	let at: int32 = from;
	while (at < end && bytes[at] != 0) {
		const name = nameAt(bytes, at, end);
		if (name === null || end - name.end < 16) { return null; }
		const sample = lengthAt(bytes, name.end);
		const across = lengthAt(bytes, name.end + 8);
		const down = lengthAt(bytes, name.end + 12);
		if (sample < 0 || sample >= EXR_SAMPLES.length) { return null; }
		if (across < 1 || across > MAX_IMAGE_SIDE || down < 1 || down > MAX_IMAGE_SIDE) { return null; }
		channels.push({
			name: name.text, sample: EXR_SAMPLES[sample], linear: bytes[name.end + 4] != 0,
			acrossEvery: across, downEvery: down, slot: -1,
		});
		at = name.end + 16;
	}
	return at < end && channels.length > 0 ? channels : null;
}

function compressionName(code: int32): string {
	return match (code) {
		10 | 11 => "HTJ2K",
		12 => "LJ2K",
		13 => "Zstandard",
		_ => `number ${code}`,
	};
}

// Gives each channel its place in a texel: luminance and chroma, else red, green and blue, else
// luminance alone, each with or without alpha (three.js EXRLoader.js:2966-3009).
function placeChannels(ref header: ExrHeader): Result<void, string> {
	const names: string[] = [];
	for (const channel of header.channels) { names.push(channel.name); }
	header.chroma = names.includes("Y") && names.includes("RY") && names.includes("BY");
	header.grey = !header.chroma && !(names.includes("R") && names.includes("G") && names.includes("B"));
	if (header.grey && !names.includes("Y")) {
		const held = names.join(", ");
		return Result.err(`it has neither R, G and B nor Y among its channels (${held})`);
	}
	const slots: string[] = header.chroma ? ["Y", "RY", "BY", "A"] : header.grey ? ["Y", "", "", "A"] : ["R", "G", "B", "A"];
	for (let c: int32 = 0; c < header.channels.length; c++) {
		const slot = slots.indexOf(names[c]) as int32;
		if (slot >= 0 && header.channels[c].sample == ExrSample.Uint) {
			return Result.err(`its channel ${names[c]} holds whole numbers, not colour`);
		}
		header.channels[c].slot = slot;
	}
	return Result.ok(null);
}

// What the attributes of a part say, before any of it is held to be right.
struct Attributes {
	channels: Vec<Channel>;
	compression: int32;
	left: int32;
	top: int32;
	width: int64;
	height: int64;
	tiled: boolean;
	tileWidth: int32;
	tileHeight: int32;
	deep: boolean;
	end: int32;
}

// One attribute of `size` bytes at `at`; one Void has no use for is passed over.
function readAttribute(
	ref found: Attributes, attribute: string, bytes: Readonly<Span<uint8>>, at: int32, size: int32,
): Result<void, string> {
	match (attribute) {
		"channels chlist" => {
			const channels = channelsIn(bytes, at, at + size);
			if (channels === null) { return Result.err("its list of channels is broken"); }
			found.channels = channels;
		},
		"compression compression" when size >= 1 => { found.compression = bytes[at] as int32; },
		"dataWindow box2i" when size >= 16 => {
			found.left = int32At(bytes, at);
			found.top = int32At(bytes, at + 4);
			found.width = (int32At(bytes, at + 8) as int64) - (found.left as int64) + 1;
			found.height = (int32At(bytes, at + 12) as int64) - (found.top as int64) + 1;
		},
		"tiles tiledesc" when size >= 9 => {
			found.tileWidth = lengthAt(bytes, at);
			found.tileHeight = lengthAt(bytes, at + 4);
		},
		"type string" => {
			found.tiled = spells(bytes, at, "tiledimage") || spells(bytes, at, "deeptile");
			found.deep = spells(bytes, at, "deep");
		},
		_ => {},
	};
	return Result.ok(null);
}

function attributesOf(bytes: Readonly<Span<uint8>>, flags: int32): Result<Attributes, string> {
	let found: Attributes = {
		channels: [], compression: -1, left: 0, top: 0, width: 0, height: 0,
		tiled: (flags & TILED) != 0, tileWidth: 0, tileHeight: 0, deep: (flags & DEEP) != 0,
		end: HEADER_AT,
	};
	while (true) {
		const name = nameAt(bytes, found.end, bytes.length);
		if (name === null) { return Result.err(CUT_HEADER); }
		found.end = name.end;
		if (name.text == "") { return Result.ok(found); }
		const kind = nameAt(bytes, name.end, bytes.length);
		if (kind === null || bytes.length - kind.end < 4) { return Result.err(CUT_HEADER); }
		const size = lengthAt(bytes, kind.end);
		const at: int32 = kind.end + 4;
		if (size < 0 || size > bytes.length - at) { return Result.err(CUT_HEADER); }
		try readAttribute(found, `${name.text} ${kind.text}`, bytes, at, size);
		found.end = at + size;
	}
}

// Whether Void draws a picture of these attributes, or why not.
function checkAttributes(found: Readonly<Attributes>): Result<void, string> {
	if (found.deep) {
		return Result.err("it is a deep picture, with several samples a pixel; flatten it first");
	}
	if (found.channels.length == 0 || found.compression < 0) { return Result.err(CUT_HEADER); }
	const problem = floatSizeProblem(found.width, found.height);
	if (problem != "") { return Result.err(problem); }
	if (found.compression >= COMPRESSIONS.length) {
		const name = compressionName(found.compression);
		return Result.err(`its compression, ${name}, is not read; save it with ZIP, PIZ or DWAA`);
	}
	if (found.tiled && (found.tileWidth < 1 || found.tileHeight < 1)) {
		return Result.err("its tiles have no size");
	}
	for (const channel of found.channels) {
		const thinned = channel.acrossEvery != 1 || channel.downEvery != 1;
		const outOfStep = found.left % channel.acrossEvery != 0
			|| found.top % channel.downEvery != 0;
		if (thinned && (found.tiled || outOfStep)) {
			return Result.err(
				`its channel ${channel.name} is thinned out of step with the picture`,
			);
		}
	}
	return Result.ok(null);
}

// The attributes of the first part, and where the chunks of its largest level are listed.
export function headerOf(bytes: Readonly<Span<uint8>>): Result<ExrHeader, string> {
	if (!isExr(bytes) || bytes.length < HEADER_AT) { return Result.err("not an OpenEXR picture"); }
	if (bytes[4] != 2) { return Result.err(`version ${bytes[4]} of OpenEXR is not read, only 2`); }
	const flags = bytes[5] as int32;
	const found = try attributesOf(bytes, flags);
	try checkAttributes(found);
	const width = found.width as int32;
	const height = found.height as int32;
	const severalParts = (flags & MULTI_PART) != 0;
	const table = severalParts ? afterOtherParts(bytes, found.end) : found.end;
	let header: ExrHeader = {
		width: width, height: height, top: found.top, channels: found.channels,
		compression: COMPRESSIONS[found.compression],
		tileWidth: found.tiled ? Math.min(found.tileWidth, width) : 0,
		tileHeight: found.tiled ? Math.min(found.tileHeight, height) : 0,
		severalParts: severalParts, chroma: false, grey: false, chunks: 0, table: table,
	};
	try placeChannels(header);
	header.chunks = found.tiled
		? piecesOf(width, header.tileWidth) * piecesOf(height, header.tileHeight)
		: piecesOf(height, linesEach(header.compression));
	if (table < 0 || (header.chunks as int64) * 8 > ((bytes.length - table) as int64)) {
		return Result.err("its list of blocks is cut short");
	}
	return Result.ok(header);
}

export function piecesOf(length: int32, piece: int32): int32 {
	return (length + piece - 1) / piece;
}

// Past the headers of the parts after the first, or -1: the tables follow the last one, the first
// part's first.
function afterOtherParts(bytes: Readonly<Span<uint8>>, from: int32): int32 {
	let at: int32 = from;
	while (true) {
		const name = nameAt(bytes, at, bytes.length);
		if (name === null) { return -1; }
		at = name.end;
		if (name.text == "") { return at; }
		while (true) {
			const kind = nameAt(bytes, at, bytes.length);
			if (kind === null || bytes.length - kind.end < 4) { return -1; }
			const size = lengthAt(bytes, kind.end);
			if (size < 0 || size > bytes.length - kind.end - 4) { return -1; }
			const next = nameAt(bytes, kind.end + 4 + size, bytes.length);
			if (next === null) { return -1; }
			at = next.end;
			if (next.text == "") { break; }
		}
	}
}
