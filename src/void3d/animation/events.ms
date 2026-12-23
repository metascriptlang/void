import { AnimationClock, AnimationError, isPlaying, setFrame, update } from "./clock";

export enum CrossingKind {
	Event,
	End,
}

// One `onEvent` or `onAnimEnd` call of Animation.update, in Heaps' order. An end carries the
// frame the clock reached, with no name.
export struct AnimationCrossing {
	kind: CrossingKind;
	frame: int32;
	name: string;
}

export struct AnimationEvent {
	frame: int32;
	name: string;
}

// Animation's `events` and `lastEvent`, the last frame the event scan visited: an event fires
// once each time the clock passes its frame.
export struct AnimationEvents {
	events: Vec<AnimationEvent>;
	lastEvent: int32;
}

const NO_EVENT_FRAME: int32 = -1;

export function empty(this typeof AnimationEvents): AnimationEvents {
	return { events: [], lastEvent: NO_EVENT_FRAME };
}

// Heaps accepts any frame and never fires one outside the clip; this refuses it.
// PENDING3D: anim-event-outside-clip-refused
export function addEvent(
	ref events: AnimationEvents,
	clock: AnimationClock,
	frame: int32,
	name: string,
): Result<void, AnimationError> {
	if (frame < 0 || frame >= clock.frameCount) {
		return Result.err(AnimationError.BadFrame);
	}
	events.events.push({ frame: frame, name: name });
	return Result.ok(null);
}

// Animation.getEventTime: the seconds from frame 0 to the first frame carrying `name`.
export function eventTime(
	this events: AnimationEvents,
	clock: AnimationClock,
	name: string,
): float64 | null {
	let first: int32 = NO_EVENT_FRAME;
	for (const event of events.events) {
		if (event.name == name && (first == NO_EVENT_FRAME || event.frame < first)) {
			first = event.frame;
		}
	}
	if (first == NO_EVENT_FRAME) { return null; }
	return (first as float64) / (clock.sampling * clock.speed);
}

// Animation.setFrame, which also forgets the last event frame, so the event of the frame landed
// on fires on the next advance.
export function seekWithEvents(
	ref clock: AnimationClock,
	ref events: AnimationEvents,
	frame: float64,
): Result<float64, AnimationError> {
	const landed: float64 = try setFrame(clock, frame);
	events.lastEvent = NO_EVENT_FRAME;
	return Result.ok(landed);
}

// Animation.update as `Object.syncRec` drives it, `while (dt > 0) dt = update(dt)`, with
// `onEvent` and `onAnimEnd` recording what they are given and leaving the clock alone. A
// negative speed reports nothing and moves as `update` does: Heaps' scan there fires only on a
// step inside one frame and then sets the clock past the time that elapsed.
// PENDING3D: anim-events-reverse-silent
export function advance(
	ref clock: AnimationClock,
	ref events: AnimationEvents,
	dt: float64,
): Result<Vec<AnimationCrossing>, AnimationError> {
	if (!Number.isFinite(dt) || !Number.isFinite(clock.speed)) {
		return Result.err(AnimationError.BadFrame);
	}
	let crossed: Vec<AnimationCrossing> = [];
	let left: float64 = dt;
	while (left > 0.0) { left = try advanceOnce(clock, events, left, crossed); }
	return Result.ok(crossed);
}

// One call of Animation.update: it stops at the first event frame or at the end and returns
// the time left.
function advanceOnce(
	ref clock: AnimationClock,
	ref events: AnimationEvents,
	dt: float64,
	ref crossed: Vec<AnimationCrossing>,
): Result<float64, AnimationError> {
	const rate: float64 = clock.speed * clock.sampling;
	if (!clock.isPlaying() || rate < 0.0) {
		const _moved: boolean = try update(clock, dt);
		return Result.ok(0.0);
	}
	const count: int32 = clock.frameCount;
	const from: int32 = scanFrame(clock.frame, count);
	let to: int32 = scanFrame(clock.frame + dt * rate, count);
	if (to >= count) { to = count - 1; }
	for (let frame = from; frame <= to; frame++) {
		if (frame == events.lastEvent) { continue; }
		events.lastEvent = frame;
		if (!collectEvents(events, frame, crossed)) { continue; }
		if (frame == count - 1) { break; }
		const left: float64 = dt - ((frame as float64) - clock.frame) / rate;
		clock.frame = frame as float64;
		return Result.ok(left);
	}
	const end: int32 = clock.loop ? count : count - 1;
	const untilEnd: float64 = ((end as float64) - clock.frame) / rate;
	if (untilEnd <= dt && untilEnd > 0.0) {
		crossed.push({ kind: CrossingKind.End, frame: end, name: "" });
		if (!clock.loop) {
			clock.frame = end as float64;
			return Result.ok(0.0);
		}
		clock.frame = 0.0;
		return Result.ok(dt - untilEnd);
	}
	const _moved: boolean = try update(clock, dt);
	return Result.ok(0.0);
}

// `Std.int`, which truncates toward zero, kept inside [-1, count] so it cannot overflow int32.
function scanFrame(at: float64, count: int32): int32 {
	if (at <= -1.0) { return -1; }
	if (at >= (count as float64)) { return count; }
	return at as int32;
}

function collectEvents(
	events: AnimationEvents,
	frame: int32,
	ref crossed: Vec<AnimationCrossing>,
): boolean {
	let found: boolean = false;
	for (const event of events.events) {
		if (event.frame != frame) { continue; }
		crossed.push({ kind: CrossingKind.Event, frame: frame, name: event.name });
		found = true;
	}
	return found;
}
