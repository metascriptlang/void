import { stop } from "../stop";

// sokol's sg_frame_stats, the members frameClock.ms reads: counted through a frame and handed
// over at commit as the previous frame's (sokol_gfx.h _sg_update_stats). The first
// DOOR_STAT_PER_FRAME_COUNT are those per-frame counts; the DOOR_STAT_RESIDENT_* after them are
// the bytes alive now, never reset per frame, and read live rather than from the previous frame.
export const DOOR_STAT_DRAWS: int32 = 0;
export const DOOR_STAT_PIPELINES: int32 = 1;
export const DOOR_STAT_PASSES: int32 = 2;
export const DOOR_STAT_BUFFER_BYTES: int32 = 3;
export const DOOR_STAT_IMAGE_BYTES: int32 = 4;
export const DOOR_STAT_UNIFORM_APPLIES: int32 = 5;
export const DOOR_STAT_UNIFORM_RING_BYTES: int32 = 6;
export const DOOR_STAT_PIPELINE_CHANGES: int32 = 7;
export const DOOR_STAT_PER_FRAME_COUNT: int32 = 8;
export const DOOR_STAT_RESIDENT_BUFFER_BYTES: int32 = 8;
export const DOOR_STAT_RESIDENT_IMAGE_BYTES: int32 = 9;
export const DOOR_STAT_RESIDENT_TARGET_BYTES: int32 = 10;
export const DOOR_STAT_COUNT: int32 = 11;

let frameStats: int64[DOOR_STAT_COUNT] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
let lastFrameStats: int64[DOOR_STAT_COUNT] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];

export function doorFrameStat(which: int32): int64 {
	if (which < 0 || which >= DOOR_STAT_COUNT) {
		stop("no frame stat " + String(which) + ", the door counts " + String(DOOR_STAT_COUNT));
	}
	return which < DOOR_STAT_PER_FRAME_COUNT ? lastFrameStats[which] : frameStats[which];
}

export struct DoorBindStats {
	groupsMade: int64;
	bindCalls: int64;
}

let bindStats: DoorBindStats = { groupsMade: 0 };

export function doorBindStats(): DoorBindStats { return bindStats; }

@inline export function countStat(which: int32, by: int64): void { frameStats[which] += by; }

export function countedThisFrame(which: int32): int64 { return frameStats[which]; }

@inline export function countGroupMade(): void { bindStats.groupsMade++; }

@inline export function countBind(): void { bindStats.bindCalls++; }

export function endFrameStats(): void {
	lastFrameStats = frameStats;
	for (let i = 0; i < DOOR_STAT_PER_FRAME_COUNT; i++) { frameStats[i] = 0; }
}

export function resetStats(): void {
	for (let i = 0; i < DOOR_STAT_COUNT; i++) {
		frameStats[i] = 0;
		lastFrameStats[i] = 0;
	}
}

export function resetBindStats(): void { bindStats = { groupsMade: 0 }; }

test "doorFrameStat answers each stat from its own slot of the previous frame" {
	resetStats();
	for (let i = 0; i < DOOR_STAT_PER_FRAME_COUNT; i++) { frameStats[i] = (i as int64) + 1; }
	endFrameStats();
	for (let i = 0; i < DOOR_STAT_PER_FRAME_COUNT; i++) {
		assert doorFrameStat(i) == (i as int64) + 1;
		assert frameStats[i] == 0;
	}
	resetStats();
}

test "the door's stat numbers stay the ones its readers use" {
	assert DOOR_STAT_DRAWS == 0;
	assert DOOR_STAT_PIPELINES == 1;
	assert DOOR_STAT_PASSES == 2;
	assert DOOR_STAT_BUFFER_BYTES == 3;
	assert DOOR_STAT_IMAGE_BYTES == 4;
	assert DOOR_STAT_UNIFORM_APPLIES == 5;
	assert DOOR_STAT_UNIFORM_RING_BYTES == 6;
	assert DOOR_STAT_PIPELINE_CHANGES == 7;
	assert DOOR_STAT_RESIDENT_BUFFER_BYTES == 8;
	assert DOOR_STAT_RESIDENT_IMAGE_BYTES == 9;
	assert DOOR_STAT_RESIDENT_TARGET_BYTES == 10;
	assert DOOR_STAT_COUNT == 11;
}
