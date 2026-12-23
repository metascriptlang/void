import { KB_SIZE_CMAP, KB_SIZE_ENCODING_RECORD, kbU16, kbU32 } from "../blob";

export struct KbCmapSubtablePointer {
	platformId: int32;
	encodingId: int32;
	at: int64;
}

export function kbGetCmapSubtable(
	m: Readonly<Span<uint8>>,
	cmap: int64,
	index: int64,
): KbCmapSubtablePointer {
	const record = cmap + KB_SIZE_CMAP + index * KB_SIZE_ENCODING_RECORD;
	return {
		platformId: m.kbU16(record),
		encodingId: m.kbU16(record + 2),
		at: cmap + m.kbU32(record + 4),
	};
}
