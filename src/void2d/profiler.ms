export const RING_CAPACITY: int32 = 1000;
export const PACE_FRAMES: int32 = 160;
export const NO_STAMP: int64 = -1;
export const NS_PER_MS: int64 = 1000000;
// A longer gap between two presents is a still screen waiting for a change, not a slow frame.
export const STILL_NS: int64 = 250 * NS_PER_MS;

export enum OverlayMode {
	Hidden,
	Minimal,
	Full,
}

export interface DurationRing {
	samples: Vec<int64>;
	capacity: int32;
	oldest: int32;
	last: int64;
}

export function durationRing(capacity: int32): DurationRing {
	if (capacity <= 0) {
		console.log(`void2d profiler: a duration ring needs a capacity above 0, got ${capacity}`);
		unreachable;
	}
	return { samples: new Array(0), capacity: capacity, oldest: 0, last: NO_STAMP };
}

export function durationCheck(ns: int64, what: string): void {
	if (ns < 0) {
		console.log(`void2d profiler: ${what} is negative (${ns} ns)`);
		unreachable;
	}
}

export function ringCount(this r: DurationRing): int32 {
	return r.samples.length as int32;
}

export function ringPush(this r: DurationRing, ns: int64): void {
	durationCheck(ns, "a ring sample");
	if (r.ringCount() < r.capacity) {
		r.samples.push(ns);
	} else {
		r.samples[r.oldest] = ns;
		r.oldest = (r.oldest + 1) % r.capacity;
	}
	r.last = ns;
}

// Sample `i` counted from the oldest.
export function ringAt(this r: DurationRing, i: int32): int64 {
	return r.samples[(r.oldest + i) % r.ringCount()];
}

export function ringSorted(this r: DurationRing): number[] {
	const sorted: number[] = new Array(0);
	const n: int32 = r.ringCount();
	for (let i: int32 = 0; i < n; i++) { sorted.push(r.samples[i] as number); }
	sorted.sort();
	return sorted;
}

export function percentileOf(sorted: number[], numerator: int32): int64 {
	const n: int32 = sorted.length as int32;
	if (n == 0) {
		console.log("void2d profiler: a percentile of an empty ring has no value");
		unreachable;
	}
	if (numerator < 0 || numerator > 100) {
		console.log(`void2d profiler: a percentile is 0 to 100, got ${numerator}`);
		unreachable;
	}
	return sorted[((n - 1) * numerator) / 100] as int64;
}

export function ringPercentile(this r: DurationRing, numerator: int32): int64 {
	return percentileOf(r.ringSorted(), numerator);
}

export function ringMax(this r: DurationRing): int64 {
	return r.ringPercentile(100);
}

export enum FramePhase {
	Idle,
	Drawing,
	Committed,
}

export struct FrameRecord {
	serial: int32;
	drawNs: int64;
	presentNs: int64;
	dirtyToPresentNs: int64;
	invalidations: int32;
	inputLatencyNs: int64;
	inputEvents: int32;
	droppedInputs: int32;
}

export interface FrameProfiler {
	draws: DurationRing;
	paces: DurationRing;
	paceDraws: DurationRing;
	presentedAt: int64;
	dirtyToPresent: DurationRing;
	inputLatency: DurationRing;
	frames: int32;
	phase: FramePhase;
	dirtyAt: int64;
	invalidations: int32;
	firstInputAt: int64;
	inputEvents: int32;
	drawStart: int64;
	commitAt: int64;
	frameDirtyAt: int64;
	frameInvalidations: int32;
	frameFirstInputAt: int64;
	frameInputEvents: int32;
	frameDroppedInputs: int32;
}

export function frameProfiler(): FrameProfiler {
	return {
		draws: durationRing(RING_CAPACITY),
		paces: durationRing(PACE_FRAMES),
		paceDraws: durationRing(PACE_FRAMES),
		presentedAt: NO_STAMP,
		dirtyToPresent: durationRing(RING_CAPACITY),
		inputLatency: durationRing(RING_CAPACITY),
		frames: 0,
		phase: FramePhase.Idle,
		dirtyAt: NO_STAMP,
		invalidations: 0,
		firstInputAt: NO_STAMP,
		inputEvents: 0,
		drawStart: NO_STAMP,
		commitAt: NO_STAMP,
		frameDirtyAt: NO_STAMP,
		frameInvalidations: 0,
		frameFirstInputAt: NO_STAMP,
		frameInputEvents: 0,
		frameDroppedInputs: 0,
	};
}

export function invalidated(this p: FrameProfiler, now: int64): void {
	durationCheck(now, "an invalidation stamp");
	if (p.phase == FramePhase.Drawing) { return; }
	if (p.dirtyAt == NO_STAMP) { p.dirtyAt = now; }
	p.invalidations = p.invalidations + 1;
}

export function inputBegin(this p: FrameProfiler, now: int64): void {
	durationCheck(now, "an input stamp");
	if (p.phase == FramePhase.Drawing) {
		p.frameDroppedInputs = p.frameDroppedInputs + 1;
		return;
	}
	if (p.firstInputAt == NO_STAMP) { p.firstInputAt = now; }
	p.inputEvents = p.inputEvents + 1;
}

export function drawBegin(this p: FrameProfiler, now: int64): void {
	durationCheck(now, "a drawBegin stamp");
	if (p.phase != FramePhase.Idle) {
		console.log(
			`void2d profiler: drawBegin at ${now} ns while frame ${p.frames} is still open ` +
			`(drawing or committed with no present recorded)`,
		);
		unreachable;
	}
	p.phase = FramePhase.Drawing;
	p.drawStart = now;
	p.frameDirtyAt = p.dirtyAt;
	p.frameInvalidations = p.invalidations;
	p.frameFirstInputAt = p.firstInputAt;
	p.frameInputEvents = p.inputEvents;
	p.frameDroppedInputs = 0;
	p.dirtyAt = NO_STAMP;
	p.invalidations = 0;
	p.firstInputAt = NO_STAMP;
	p.inputEvents = 0;
}

export function commit(this p: FrameProfiler, now: int64): void {
	if (p.phase != FramePhase.Drawing) {
		console.log(`void2d profiler: commit at ${now} ns with no drawBegin open`);
		unreachable;
	}
	if (now < p.drawStart) {
		console.log(
			`void2d profiler: commit at ${now} ns is before drawBegin at ${p.drawStart} ns`,
		);
		unreachable;
	}
	p.phase = FramePhase.Committed;
	p.commitAt = now;
}

export function present(
	this p: FrameProfiler,
	presentStart: int64,
	presentEnd: int64,
): FrameRecord {
	if (p.phase != FramePhase.Committed) {
		console.log(
			`void2d profiler: present at ${presentStart} ns ` +
			`before the frame was drawn and committed`,
		);
		unreachable;
	}
	if (presentStart < p.commitAt) {
		console.log(
			`void2d profiler: present starts at ${presentStart} ns, ` +
			`before commit at ${p.commitAt} ns`,
		);
		unreachable;
	}
	if (presentEnd < presentStart) {
		console.log(
			`void2d profiler: present ends at ${presentEnd} ns, ` +
			`before it started at ${presentStart} ns`,
		);
		unreachable;
	}
	const drawNs: int64 = p.commitAt - p.drawStart;
	const dirtyNs: int64 = p.frameDirtyAt == NO_STAMP ? NO_STAMP : presentEnd - p.frameDirtyAt;
	const inputNs: int64 = p.frameFirstInputAt == NO_STAMP
		? NO_STAMP
		: presentEnd - p.frameFirstInputAt;
	p.phase = FramePhase.Idle;
	p.frames = p.frames + 1;
	p.draws.ringPush(drawNs);
	if (p.presentedAt != NO_STAMP && presentEnd - p.presentedAt < STILL_NS) {
		p.paces.ringPush(presentEnd - p.presentedAt);
		p.paceDraws.ringPush(drawNs);
	}
	p.presentedAt = presentEnd;
	if (dirtyNs != NO_STAMP) {
		p.dirtyToPresent.ringPush(dirtyNs);
	}
	if (inputNs != NO_STAMP) { p.inputLatency.ringPush(inputNs); }
	return {
		serial: p.frames,
		drawNs: drawNs,
		presentNs: presentEnd - presentStart,
		dirtyToPresentNs: dirtyNs,
		invalidations: p.frameInvalidations,
		inputLatencyNs: inputNs,
		inputEvents: p.frameInputEvents,
		droppedInputs: p.frameDroppedInputs,
	};
}

export struct FrameCounters {
	void2dDraws: int32;
	uiInstances: int32;
	spriteInstances: int32;
	uploadBytes: int32;
	uploads: int32;
	doorMeasured: boolean;
	doorDraws: int32;
	doorPipelines: int32;
	doorPasses: int32;
	doorBufferBytes: int32;
	doorImageBytes: int32;
}

export function noCounters(): FrameCounters {
	return {
		void2dDraws: 0,
		uiInstances: 0,
		spriteInstances: 0,
		uploadBytes: 0,
		uploads: 0,
		doorMeasured: false,
		doorDraws: 0,
		doorPipelines: 0,
		doorPasses: 0,
		doorBufferBytes: 0,
		doorImageBytes: 0,
	};
}
