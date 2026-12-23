import { FontId } from "../textStyle";
import { Presentation } from "./types";

const FONT_SHIFT: uint64 = 40;
const MODE_SHIFT: uint64 = 32;

let resolved: Map<uint64, int32> = new Map<uint64, int32>();
let resolutionEpoch: int32 = 0;

// Bumped whenever face resolution may answer differently, so a shape cached under the old
// answer is dropped (textLayout.ms shapedLine).
export function fontResolutionEpoch(): int32 { return resolutionEpoch; }

export function forgetResolutions(): void {
	resolved = new Map<uint64, int32>();
	resolutionEpoch = resolutionEpoch + 1;
}

export function resolutionKey(font: FontId, codepoint: int32, mode: Presentation): uint64 {
	return (((font as int32) as uint64) << FONT_SHIFT) |
		(((mode as int32) as uint64) << MODE_SHIFT) | (codepoint as uint64);
}

export function resolvedSlot(key: uint64): int32 | null {
	return resolved.get(key);
}

export function rememberSlot(key: uint64, slot: int32): void {
	resolved.set(key, slot);
}

export function forgetResolved(font: FontId): void {
	const owner: uint64 = (font as int32) as uint64;
	const owned: uint64[] = [];
	for (const key of resolved.keys()) {
		if ((key >> FONT_SHIFT) == owner) { owned.push(key); }
	}
	for (const key of owned) { resolved.delete(key); }
}
