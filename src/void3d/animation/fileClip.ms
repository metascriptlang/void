// A glTF or FBX clip on Animation's clock, so `advance` reports its events and its end as it does
// for a clip made in code:
//
//     const clock = try AnimationClock.forClip(walk, true);
//     const _step = try addEvent(events, clock, clock.frameAt(0.35), "step");
//     for (const crossed of try advance(clock, events, dt)) { … }
//     const _posed = try pose.samplePose(clock.seconds());

import { GltfAnimation } from "../gltf/data";
import { AnimationClock, AnimationError, Interpolation, forFrames } from "./clock";

const FRAMES_A_SECOND: float64 = 60.0;

function lastKey(times: Readonly<Span<float32>>): float64 {
	return times.length == 0 ? 0.0 : times[times.length - 1] as float64;
}

// AnimationClip::duration of bevy_animation: where the last key of any track stands.
export function clipSeconds(this clip: Readonly<GltfAnimation>): float64 {
	let longest: float64 = 0.0;
	for (const track of clip.tracks) { longest = Math.max(longest, lastKey(track.curve.times)); }
	for (const track of clip.weightTracks) { longest = Math.max(longest, lastKey(track.curve.times)); }
	for (const track of clip.pointerTracks) { longest = Math.max(longest, lastKey(track.curve.times)); }
	return longest;
}

// About FRAMES_A_SECOND frames a second, a whole number of them in the clip, so that a loop is as
// long as the clip. One that does not loop has a frame more, its last pose, which it ends on.
// PENDING3D: anim-file-clip-loops-on-its-last-key
export function forClip(
	this typeof AnimationClock, clip: Readonly<GltfAnimation>, loops: boolean,
): Result<AnimationClock, AnimationError> {
	const length: float64 = clip.clipSeconds();
	const steps: float64 = Math.max(1.0, Math.round(length * FRAMES_A_SECOND));
	const sampling: float64 = length > 0.0 ? steps / length : FRAMES_A_SECOND;
	const count: int32 = (steps as int32) + (loops || length <= 0.0 ? 0 : 1);
	let clock = try AnimationClock.forFrames(count, sampling, Interpolation.Linear);
	clock.loop = loops;
	return Result.ok(clock);
}

// A clip played once stays at its end, where Heaps' clock runs on to `frameCount`.
export function seconds(this clock: AnimationClock): float64 {
	const last: int32 = clock.loop ? clock.frameCount : clock.frameCount - 1;
	return Math.min(clock.frame, last as float64) / clock.sampling;
}

export function frameAt(this clock: AnimationClock, seconds: float64): int32 {
	return Math.round(seconds * clock.sampling) as int32;
}
