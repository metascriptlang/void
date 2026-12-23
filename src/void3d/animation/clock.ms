export enum Interpolation {
	Linear,
	Step,
}

export enum AnimationError {
	NoFrames,
	BadSampling,
	BadFrame,
	BadMesh,
	TrackLength,
	TargetNotFound,
	NotBound,
	StaleTarget,
	NotAMeshNode,
	InterpolatedMeshFrames,
	FrameTopology,
	UploadRefused,
	StaleMesh,
	ForeignMesh,
	Instance,
}

// Animation's `frameCount`, `sampling` (frames per second), `speed`, `frame`, `loop`, `pause`.
// `frame` stays float64 as Heaps' Float is: a clock may run for hours.
export struct AnimationClock {
	frameCount: int32;
	sampling: float64;
	speed: float64;
	frame: float64;
	loop: boolean;
	pause: boolean;
	interpolation: Interpolation;
}

// The two keys a pose blends and the weight of the second, the prelude of Heaps' `sync`.
export struct KeyPair {
	first: int32;
	second: int32;
	weight: float32;
}

const PLAYING_EPSILON: float64 = 0.000001;
export const HOLD_FIRST: KeyPair = { first: 0, second: 0, weight: 0.0 };

export function forFrames(
	this typeof AnimationClock,
	frameCount: int32,
	sampling: float64,
	interpolation: Interpolation,
): Result<AnimationClock, AnimationError> {
	if (frameCount < 1) { return Result.err(AnimationError.NoFrames); }
	if (!Number.isFinite(sampling) || sampling <= 0.0) {
		return Result.err(AnimationError.BadSampling);
	}
	return Result.ok({
		frameCount: frameCount,
		sampling: sampling,
		speed: 1.0,
		frame: 0.0,
		loop: true,
		pause: false,
		interpolation: interpolation,
	});
}

export function isPlaying(this clock: AnimationClock): boolean {
	return !clock.pause && Math.abs(clock.speed) > PLAYING_EPSILON;
}

export function isFinished(this clock: AnimationClock): boolean {
	return !clock.loop && clock.frame >= (clock.frameCount as float64);
}

export function duration(this clock: AnimationClock): float64 {
	return (clock.frameCount as float64) / (clock.sampling * clock.speed);
}

export function samePair(this a: KeyPair, b: KeyPair): boolean {
	return a.first == b.first && a.second == b.second && a.weight == b.weight;
}

// Heaps' `getIFrame` plus the clamps that open `LinearAnimation.sync`, except that this never
// extrapolates: Heaps' weight leaves [0, 1] inside a one-shot's last interval and below frame 0.
// PENDING3D: anim-never-extrapolates
export function keys(this clock: AnimationClock): KeyPair {
	const count: int32 = clock.frameCount;
	if (count <= 1) { return HOLD_FIRST; }
	const last: int32 = count - 1;
	const at: float64 = clock.interpolation == Interpolation.Step
		? Math.floor(clock.frame)
		: clock.frame;
	if (at <= 0.0) { return HOLD_FIRST; }
	const end: int32 = clock.loop ? count : last;
	if (at >= (end as float64)) { return { first: last, second: last, weight: 0.0 }; }
	const first: int32 = at as int32;
	const weight: float32 = (at - (first as float64)) as float32;
	if (weight == 0.0) { return { first: first, second: first, weight: 0.0 }; }
	return { first: first, second: (first + 1) % count, weight: weight };
}

// Animation.update without events and `onAnimEnd`, which `advance` reports. It answers whether
// the sampled keys moved, which is what a host on demand pacing needs.
export function update(ref clock: AnimationClock, dt: float64): Result<boolean, AnimationError> {
	if (!clock.isPlaying()) { return Result.ok(false); }
	const count: float64 = clock.frameCount as float64;
	let next: float64 = clock.frame + dt * clock.speed * clock.sampling;
	if (!Number.isFinite(next)) { return Result.err(AnimationError.BadFrame); }
	if (next >= count) {
		next = clock.loop ? next % count : count;
	}
	const before: KeyPair = clock.keys();
	clock.frame = next;
	return Result.ok(!before.samePair(clock.keys()));
}

// Animation.setFrame's two `while` loops, taken in one step: the result lies in [0, frameCount],
// and a positive exact multiple lands on frameCount itself, as the loops do.
export function setFrame(
	ref clock: AnimationClock,
	frame: float64,
): Result<float64, AnimationError> {
	if (!Number.isFinite(frame)) { return Result.err(AnimationError.BadFrame); }
	const count: float64 = clock.frameCount as float64;
	let wrapped: float64 = frame;
	if (wrapped > count) {
		wrapped = wrapped % count;
		if (wrapped == 0.0) { wrapped = count; }
	} else if (wrapped < 0.0) {
		wrapped = wrapped % count;
		if (wrapped < 0.0) { wrapped = wrapped + count; }
	}
	clock.frame = wrapped;
	return Result.ok(wrapped);
}

// LinearAnimation.sync's alpha and property curves, one value per frame blended as
// `values[frame1] * k1 + values[frame2] * k2` over the keys this clock samples.
export function sampleCurve(
	this clock: AnimationClock,
	values: Readonly<Span<float32>>,
): Result<float32, AnimationError> {
	if (clock.frameCount < 1) { return Result.err(AnimationError.NoFrames); }
	if ((values.length as int32) != clock.frameCount) {
		return Result.err(AnimationError.TrackLength);
	}
	const pair: KeyPair = clock.keys();
	const weight: float64 = pair.weight as float64;
	const first: float64 = values[pair.first] as float64;
	const second: float64 = values[pair.second] as float64;
	return Result.ok((first * (1.0 - weight) + second * weight) as float32);
}

export struct UvOffset {
	u: float32;
	v: float32;
}

// LinearAnimation's UV curve: `uvs` holds u then v for each frame. At a whole frame the result
// is that key's offset modulo 1, where Heaps may answer it plus or minus 1, the same texel under
// the repeat wrap Heaps sets for it.
export function sampleUvCurve(
	this clock: AnimationClock,
	uvs: Readonly<Span<float32>>,
): Result<UvOffset, AnimationError> {
	if (clock.frameCount < 1) { return Result.err(AnimationError.NoFrames); }
	if ((uvs.length as int32) != clock.frameCount * 2) {
		return Result.err(AnimationError.TrackLength);
	}
	const pair: KeyPair = clock.keys();
	const weight: float64 = pair.weight as float64;
	const first: int32 = pair.first * 2;
	const second: int32 = pair.second * 2;
	return Result.ok({
		u: uvLerp(uvs[first], uvs[second], weight),
		v: uvLerp(uvs[first + 1], uvs[second + 1], weight),
	});
}

// LinearAnimation.uvLerp: both ends taken modulo 1, the first moved by one whole turn when that
// brings it within half a turn of the second.
function uvLerp(from: float32, to: float32, weight: float64): float32 {
	let start: float64 = (from as float64) % 1.0;
	const end: float64 = (to as float64) % 1.0;
	if (start < end - 0.5) {
		start = start + 1.0;
	} else if (start > end + 0.5) {
		start = start - 1.0;
	}
	return (start * (1.0 - weight) + end * weight) as float32;
}
