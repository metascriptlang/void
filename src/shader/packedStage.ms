// A shader stage a build holds zstd-compressed (scripts/pack-stages.sh, scripts/pack-modules.sh),
// unpacked when its module is made. The decoded bytes are the module's and are not kept.

import { zstdDecode } from "../assets/zstd";

function unpacked(base64: string, size: int32, stage: string): uint8[] {
	const packed: uint8[] = [...Buffer.fromString(base64, "base64")];
	const plain = zstdDecode(packed, size);
	if (plain === null || plain!.length != size) {
		console.error(`packed shader stage ${stage} does not decompress`);
		unreachable;
	}
	return plain!;
}

export function unpackedStage(base64: string, size: int32, stage: string): Vec<uint8> {
	const plain: uint8[] = unpacked(base64, size, stage);
	return [...plain];
}

export function unpackedText(base64: string, size: int32, stage: string): string {
	return Buffer.from(unpacked(base64, size, stage)).toString();
}
