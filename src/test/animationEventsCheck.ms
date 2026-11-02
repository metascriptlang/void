import {
	AnimationClock,
	AnimationCrossing,
	AnimationError,
	AnimationEvents,
	CrossingKind,
	Interpolation,
	UvOffset,
	addEvent,
	advance,
	setFrame,
	seekWithEvents,
} from "../void3d/animation";
import { approx } from "./helpers";

function clockOf(frames: int32, sampling: float64, interpolation: Interpolation): AnimationClock {
	const made: Result<AnimationClock, AnimationError> =
		AnimationClock.forFrames(frames, sampling, interpolation);
	if (made.ok) { return made.value; }
	return {
		frameCount: 0,
		sampling: 0.0,
		speed: 0.0,
		frame: 0.0,
		loop: false,
		pause: true,
		interpolation: interpolation,
	};
}

function eventsOn(clock: AnimationClock, frames: Readonly<Span<int32>>, names: Readonly<Span<string>>): AnimationEvents {
	let events: AnimationEvents = AnimationEvents.empty();
	for (let i = 0; i < frames.length; i++) {
		const added: Result<void, AnimationError> = addEvent(events, clock, frames[i], names[i]);
		if (!added.ok) { return AnimationEvents.empty(); }
	}
	return events;
}

function spelled(crossed: Readonly<Span<AnimationCrossing>>): string {
	let text: string = "";
	for (const crossing of crossed) {
		const name: string = crossing.kind == CrossingKind.End ? "end" : crossing.name;
		text = text.length == 0 ? `${name}@${crossing.frame}` : `${text} ${name}@${crossing.frame}`;
	}
	return text;
}

function stepped(ref clock: AnimationClock, ref events: AnimationEvents, dt: float64): string {
	const crossed: Result<Vec<AnimationCrossing>, AnimationError> = advance(clock, events, dt);
	if (!crossed.ok) { return "error"; }
	return spelled(crossed.value);
}

test "an event must lie inside the clip, and its time counts speed and sampling" {
	const clock: AnimationClock = { ...clockOf(10, 10.0, Interpolation.Linear), speed: 2.0 };
	let events: AnimationEvents = AnimationEvents.empty();
	assert !addEvent(events, clock, 10, "late").ok;
	assert !addEvent(events, clock, -1, "early").ok;
	assert addEvent(events, clock, 5, "hit").ok;
	assert addEvent(events, clock, 3, "hit").ok;
	const at: float64 | null = events.eventTime(clock, "hit");
	assert at !== null && at == 0.15;
	assert events.eventTime(clock, "miss") === null;
}

test "an event fires when a step reaches its frame, inclusive, and not before" {
	let clock: AnimationClock = clockOf(10, 1.0, Interpolation.Linear);
	let events: AnimationEvents = eventsOn(clock, [2], ["a"]);
	assert stepped(clock, events, 1.5) == "";
	assert stepped(clock, events, 0.375) == "";
	assert clock.frame == 1.875;
	let exact: AnimationClock = { ...clock, frame: 1.5 };
	let exactEvents: AnimationEvents = eventsOn(exact, [2], ["a"]);
	assert stepped(exact, exactEvents, 0.5) == "a@2";
	assert exact.frame == 2.0;
	assert stepped(exact, exactEvents, 0.5) == "";
	assert exact.frame == 2.5;
}

test "the event of the frame a clock starts on fires once" {
	let clock: AnimationClock = clockOf(10, 1.0, Interpolation.Linear);
	let events: AnimationEvents = eventsOn(clock, [0], ["start"]);
	assert stepped(clock, events, 0.25) == "start@0";
	assert stepped(clock, events, 0.25) == "";
	assert clock.frame == 0.5;
}

test "one step past several event frames reports each in order and keeps its time" {
	let clock: AnimationClock = clockOf(10, 1.0, Interpolation.Linear);
	let events: AnimationEvents = eventsOn(clock, [5, 2, 2], ["b", "a", "a2"]);
	assert stepped(clock, events, 6.5) == "a@2 a2@2 b@5";
	assert clock.frame == 6.5;
}

test "speed scales the step and the time an event frame takes to reach" {
	let clock: AnimationClock = { ...clockOf(10, 1.0, Interpolation.Linear), speed: 2.0 };
	let events: AnimationEvents = eventsOn(clock, [4], ["e"]);
	assert stepped(clock, events, 2.5) == "e@4";
	assert clock.frame == 5.0;
}

test "a loop reports its last frame's event, the end, then frame 0's event" {
	let clock: AnimationClock = { ...clockOf(4, 1.0, Interpolation.Linear), frame: 2.5 };
	let events: AnimationEvents = eventsOn(clock, [0, 3], ["a", "c"]);
	assert stepped(clock, events, 2.0) == "c@3 end@4 a@0";
	assert clock.frame == 0.5;
}

test "a step longer than the clip reports every pass through it" {
	let clock: AnimationClock = clockOf(2, 1.0, Interpolation.Linear);
	let events: AnimationEvents = eventsOn(clock, [1], ["b"]);
	assert stepped(clock, events, 5.0) == "b@1 end@2 b@1 end@2 b@1";
	assert clock.frame == 1.0;
}

test "a one-shot reports its end once, on its last key, and finishes on the next step" {
	let clock: AnimationClock = {
		...clockOf(4, 1.0, Interpolation.Linear),
		frame: 2.5,
		loop: false,
	};
	let events: AnimationEvents = AnimationEvents.empty();
	assert stepped(clock, events, 2.0) == "end@3";
	assert clock.frame == 3.0 && !clock.isFinished();
	assert stepped(clock, events, 1.0) == "";
	assert clock.isFinished();
	assert stepped(clock, events, 1.0) == "";
}

test "a paused clock reports nothing and stays" {
	let clock: AnimationClock = { ...clockOf(4, 1.0, Interpolation.Linear), pause: true };
	let events: AnimationEvents = eventsOn(clock, [0, 1], ["a", "b"]);
	assert stepped(clock, events, 3.0) == "";
	assert clock.frame == 0.0;
}

test "a clock running backward reports nothing and moves as update does" {
	let clock: AnimationClock = {
		...clockOf(4, 1.0, Interpolation.Linear),
		frame: 2.5,
		speed: -1.0,
	};
	let events: AnimationEvents = eventsOn(clock, [2], ["back"]);
	assert stepped(clock, events, 0.25) == "";
	assert clock.frame == 2.25;
}

test "seeking forgets the last event frame, so the event of the frame landed on fires again" {
	let clock: AnimationClock = clockOf(10, 1.0, Interpolation.Linear);
	let events: AnimationEvents = eventsOn(clock, [1], ["e"]);
	assert stepped(clock, events, 1.5) == "e@1";
	assert setFrame(clock, 1.25).ok;
	assert stepped(clock, events, 0.125) == "";
	assert seekWithEvents(clock, events, 1.25).ok;
	assert stepped(clock, events, 0.125) == "e@1";
	assert clock.frame == 1.375;
}

test "a non-finite step is refused and leaves the clock where it was" {
	let clock: AnimationClock = { ...clockOf(4, 1.0, Interpolation.Linear), frame: 1.5 };
	let events: AnimationEvents = eventsOn(clock, [2], ["e"]);
	const infinite: float64 = 1.0 / 0.0;
	assert stepped(clock, events, infinite) == "error";
	assert clock.frame == 1.5;
}

test "a curve blends the two keys around the frame, and a loop blends last into first" {
	const values: float32[] = [0.0, 1.0, 0.5, 0.25];
	const clock: AnimationClock = { ...clockOf(4, 1.0, Interpolation.Linear), frame: 1.5 };
	const middle: Result<float32, AnimationError> = clock.sampleCurve(values);
	assert middle.ok && approx(middle.value, 0.75);
	const late: AnimationClock = { ...clock, frame: 3.5 };
	const wrapped: Result<float32, AnimationError> = late.sampleCurve(values);
	assert wrapped.ok && approx(wrapped.value, 0.125);
}

test "a one-shot's curve holds its last key where Heaps extrapolates" {
	const values: float32[] = [0.0, 1.0, 0.5, 0.25];
	const clock: AnimationClock = {
		...clockOf(4, 1.0, Interpolation.Linear),
		frame: 3.5,
		loop: false,
	};
	const held: Result<float32, AnimationError> = clock.sampleCurve(values);
	assert held.ok && held.value == 0.25;
}

test "a stepped curve shows the key reached, and a curve needs one value per frame" {
	const values: float32[] = [0.0, 1.0, 0.5, 0.25];
	const clock: AnimationClock = { ...clockOf(4, 1.0, Interpolation.Step), frame: 1.75 };
	const step: Result<float32, AnimationError> = clock.sampleCurve(values);
	assert step.ok && step.value == 1.0;
	const short: float32[] = [0.0, 1.0];
	const refused: Result<float32, AnimationError> = clock.sampleCurve(short);
	assert !refused.ok && refused.error == AnimationError.TrackLength;
}

test "a UV curve scrolls each axis the short way round" {
	const uvs: float32[] = [0.9, 0.2, 0.1, 0.4];
	const clock: AnimationClock = { ...clockOf(2, 1.0, Interpolation.Linear), frame: 0.5 };
	const half: Result<UvOffset, AnimationError> = clock.sampleUvCurve(uvs);
	assert half.ok && approx(half.value.u, 0.0) && approx(half.value.v, 0.3);
	const early: AnimationClock = { ...clock, frame: 0.25 };
	const quarter: Result<UvOffset, AnimationError> = early.sampleUvCurve(uvs);
	assert quarter.ok && approx(quarter.value.u, -0.05) && approx(quarter.value.v, 0.25);
}

test "a UV key is taken modulo 1, and a UV curve needs a pair per frame" {
	const uvs: float32[] = [1.25, -0.5, 0.25, 0.5];
	const clock: AnimationClock = clockOf(2, 1.0, Interpolation.Linear);
	const first: Result<UvOffset, AnimationError> = clock.sampleUvCurve(uvs);
	assert first.ok && approx(first.value.u, 0.25) && approx(first.value.v, -0.5);
	const odd: float32[] = [0.0, 0.0, 0.0];
	const refused: Result<UvOffset, AnimationError> = clock.sampleUvCurve(odd);
	assert !refused.ok && refused.error == AnimationError.TrackLength;
}
