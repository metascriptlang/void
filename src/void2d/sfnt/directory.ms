import { sfntSourceRead } from "../sfntSource";

export function fileU32(p: uint8[], at: int32): int64 {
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
	let buf: uint8[] = new Array<uint8>(length as int32);
	if (!src.read(at, buf)) { return null; }
	return buf;
}

struct TableSpan {
	offset: int64;
	length: int64;
	found: boolean;
}

export function findTable(directory: uint8[], tables: int32, fileSize: int64, tag: int64): TableSpan {
	for (let i: int32 = 0; i < tables; i++) {
		const record: int32 = 16 * i;
		if (fileU32(directory, record) != tag) { continue; }
		const offset = fileU32(directory, record + 8);
		const length = fileU32(directory, record + 12);
		if (offset > fileSize || length > fileSize - offset) { continue; }
		return { offset: offset, length: length, found: true };
	}
	return { offset: 0, length: 0, found: false };
}

export function has(directory: uint8[], tables: int32, fileSize: int64, tag: int64): boolean {
	return findTable(directory, tables, fileSize, tag).found;
}
