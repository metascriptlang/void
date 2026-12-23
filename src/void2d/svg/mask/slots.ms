import { SvgImage } from "../image";
import { SvgRefusal, SvgStatus } from "../refusal";

const MAX_SLOTS: int32 = 0xffff;
const MAX_GENERATION: int32 = 0x7fff;

let slotImages: (SvgImage | null)[] = [];
let slotGenerations: int32[] = [];
let capacity: int32 = 0;

function handleOf(slot: int32): int32 {
	return (slotGenerations[slot] << 16) | (slot + 1);
}

export function takeSlot(image: SvgImage): Result<int32, SvgRefusal> {
	for (let i: int32 = 0; i < capacity; i++) {
		if (slotImages[i] == null && slotGenerations[i] != 0) {
			slotImages[i] = image;
			return Result.ok(handleOf(i));
		}
	}
	if (capacity >= MAX_SLOTS) {
		return Result.err({
			status: SvgStatus.NoMemory,
			reason: `more than ${MAX_SLOTS} SVGs alive or retired`,
		});
	}
	const grown = Math.min(capacity > 0 ? capacity * 2 : 16, MAX_SLOTS);
	for (let i = capacity; i < grown; i++) {
		slotImages.push(null);
		slotGenerations.push(1);
	}
	const slot = capacity;
	capacity = grown;
	slotImages[slot] = image;
	return Result.ok(handleOf(slot));
}

function slotOf(handle: int32): int32 | null {
	if (handle < 1) {
		return null;
	}
	const slot = (handle & 0xffff) - 1;
	if (slot < 0 || slot >= capacity) {
		return null;
	}
	if (slotImages[slot] == null || slotGenerations[slot] != handle >> 16) {
		return null;
	}
	return slot;
}

export function maskImageOf(handle: int32): SvgImage | null {
	const slot = slotOf(handle);
	return slot === null ? null : slotImages[slot];
}

export function freeSlot(handle: int32): boolean {
	const slot = slotOf(handle);
	if (slot === null) {
		return false;
	}
	slotImages[slot] = null;
	slotGenerations[slot] =
		slotGenerations[slot] >= MAX_GENERATION ? 0 : slotGenerations[slot] + 1;
	return true;
}

export function maskLive(): int32 {
	let live: int32 = 0;
	for (let i: int32 = 0; i < capacity; i++) {
		if (slotImages[i] != null) {
			live += 1;
		}
	}
	return live;
}
