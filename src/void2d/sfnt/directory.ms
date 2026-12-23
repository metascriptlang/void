import { sfntSourceRead } from "../sfntSource";

const MAX_TABLES: int32 = 512;
const TAG_TTCF: int64 = 0x74746366;
const TAG_OTTO: int64 = 0x4F54544F;
const TAG_TRUE: int64 = 0x74727565;

function fileU32(p: uint8[], at: int32): int64 {
	return ((p[at] as int64) << 24) | ((p[at + 1] as int64) << 16) |
		((p[at + 2] as int64) << 8) | (p[at + 3] as int64);
}

// Where a peek reads from: the bytes of a held face given directly, or the path through the
// source seam (held bytes by name, else the file).
export struct Source {
	path: string;
	bytes: uint8[];
	direct: boolean;
	size: int64;
}

function read(this src: Source, at: int64, into: Span<uint8>): boolean {
	if (src.direct) {
		const length = into.length as int64;
		if (at > src.size || length > src.size - at) { return false; }
		for (let i: int64 = 0; i < length; i++) { into[i] = src.bytes[at + i]; }
		return true;
	}
	return sfntSourceRead(src.path, at, into);
}

export function readRange(this src: Source, at: int64, length: int64): uint8[] | null {
	if (at > src.size || length > src.size - at) { return null; }
	const buf: uint8[] = new Array<uint8>(length as int32);
	return src.read(at, buf) ? buf : null;
}

export struct TableSpan {
	offset: int64;
	length: int64;
}

export struct Directory {
	records: uint8[];
	tables: int32;
	fileSize: int64;
}

export function table(this d: Directory, tag: int64): TableSpan | null {
	for (let i: int32 = 0; i < d.tables; i++) {
		const record: int32 = 16 * i;
		if (fileU32(d.records, record) != tag) { continue; }
		const offset = fileU32(d.records, record + 8);
		const length = fileU32(d.records, record + 12);
		if (offset > d.fileSize || length > d.fileSize - offset) { continue; }
		return { offset, length };
	}
	return null;
}

export function holds(this d: Directory, tag: int64): boolean {
	return d.table(tag) != null;
}

function collectionFace(src: Source, header: uint8[], index: int32): int64 | null {
	if (index < 0 || (index as int64) >= fileU32(header, 8)) { return null; }
	const offset = src.readRange(12 + 4 * (index as int64), 4);
	return offset == null ? null : fileU32(offset, 0);
}

export function readDirectory(src: Source, index: int32): Directory | null {
	let head = src.readRange(0, 12);
	if (head == null) { return null; }
	let start: int64 = 0;
	if (fileU32(head, 0) == TAG_TTCF) {
		const face = collectionFace(src, head, index);
		if (face == null) { return null; }
		start = face;
		head = src.readRange(start, 12);
		if (head == null) { return null; }
	} else if (index != 0) {
		return null;
	}
	const version = fileU32(head, 0);
	if (version != 0x00010000 && version != TAG_OTTO && version != TAG_TRUE) { return null; }
	const tables: int32 = ((head[4] as int32) << 8) | (head[5] as int32);
	if (tables == 0 || tables > MAX_TABLES) { return null; }
	const records = src.readRange(start + 12, 16 * (tables as int64));
	return records == null ? null : { records, tables, fileSize: src.size };
}
