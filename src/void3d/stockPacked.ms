// A stock stage stockStages/ holds packed (scripts/pack-stages.sh), unpacked when its row's module
// is first made. The decoded bytes are the module's and are not kept.

import { zstdDecode } from "../assets/zstd";
import { stop } from "./stop";

function unpacked(base64: string, size: int32, stage: string): uint8[] {
	const packed: uint8[] = [...Buffer.fromString(base64, "base64")];
	const plain = zstdDecode(packed, size);
	if (plain === null || plain!.length != size) {
		stop(`stock stage ${stage} does not decompress`);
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
