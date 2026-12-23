import {
	vulkanCmdTimestamp,
	vulkanQueryPoolCreate,
	vulkanQueryPoolDestroy,
	vulkanQueryTicks,
	vulkanTimestampPeriod,
	vulkanTimestampValidBits,
} from "./vulkan.h";
import { QUERY_TIMESTAMP } from "./constants";

@passC("-I../../../deps/vulkan-headers/include");

const VULKAN_OK: int32 = 0;
const NANOSECONDS_PER_MILLISECOND: float64 = 1000000.0;

export struct FrameTime {
	// 0 where the queue writes no timestamps.
	pool: uint64;
	ended: Vec<boolean>;
	lastEnd: uint64;
	untakenMs: float64;
}

export function noFrameTime(): FrameTime { return { pool: 0, ended: [], lastEnd: 0, untakenMs: 0.0 }; }

export function openFrameTime(ref t: FrameTime, slots: int32): int32 {
	t = noFrameTime();
	if (vulkanTimestampValidBits() == 0) { return VULKAN_OK; }
	for (let i = 0; i < slots; i++) { t.ended.push(false); }
	let pool: uint64 = 0;
	const code = vulkanQueryPoolCreate(QUERY_TIMESTAMP, (slots * 2) as uint32, pool);
	t.pool = pool;
	return code;
}

export function closeFrameTime(ref t: FrameTime): void {
	if (t.pool != 0) { vulkanQueryPoolDestroy(t.pool); }
	t = noFrameTime();
}

export function stampStart(ref t: FrameTime, slot: int32): int32 {
	if (t.pool == 0) { return VULKAN_OK; }
	t.ended[slot] = false;
	return vulkanCmdTimestamp(t.pool, (slot * 2) as uint32, 0);
}

export function stampEnd(ref t: FrameTime, slot: int32): int32 {
	if (t.pool == 0) { return VULKAN_OK; }
	t.ended[slot] = true;
	return vulkanCmdTimestamp(t.pool, (slot * 2 + 1) as uint32, 1);
}

// The ticks the GPU spent on a frame alone: from its start, or from the end of the frame before
// where that came later, as Swappy's fence thread takes a frame up (SwappyVkBase.cpp:380-397 @044fd03).
export function frameTicks(start: uint64, end: uint64, lastEnd: uint64, validBits: uint32): uint64 {
	const mask: uint64 = validBits >= 64 ? 0xFFFFFFFFFFFFFFFF : ((1 as uint64) << (validBits as uint64)) - 1;
	const whole: uint64 = (end - start) & mask;
	const shared: uint64 = (lastEnd - start) & mask;
	return lastEnd != 0 && shared < whole ? whole - shared : whole;
}

// Call it once the slot's last frame is finished.
export function readFrameTime(ref t: FrameTime, slot: int32): int32 {
	if (t.pool == 0 || !t.ended[slot]) { return VULKAN_OK; }
	t.ended[slot] = false;
	let ticks: uint64[2] = [0, 0];
	const code = vulkanQueryTicks(t.pool, (slot * 2) as uint32, 2, ticks[0]);
	if (code != VULKAN_OK) { return code; }
	const own = frameTicks(ticks[0], ticks[1], t.lastEnd, vulkanTimestampValidBits());
	t.lastEnd = ticks[1];
	t.untakenMs += (own as float64) * (vulkanTimestampPeriod() as float64) / NANOSECONDS_PER_MILLISECOND;
	return VULKAN_OK;
}

export function takeFrameMs(ref t: FrameTime): float64 {
	const ms = t.untakenMs;
	t.untakenMs = 0.0;
	return ms;
}
