// h3d.anim, cut to what a scene of tens of retained nodes needs: a clock (Animation), object
// keyframes that write a node's local transform (LinearAnimation), and vertex-baked frames that
// swap which uploaded mesh a node draws. docs/VOID3D.md "M9 as built" lists what is not ported.
import { vec3 } from "../math/math3d";
import { PassState, passState } from "../gpu/door";
import { MeshData, copy } from "./meshData";
import {
	DrawContext,
	MeshId,
	NO_MESH,
	HandleError,
	MeshUploadError,
	addMeshData,
	pinMesh,
	unpinMesh,
	tallyMeshPin,
	clearMeshTally,
	releaseMesh,
} from "./draw";
import {
	Scene3D, NodeId3D, NodeKind, Transform3D, SceneError, NO_NODE_ID,
	setMeshOf, setAnimatedLocal,
} from "./scene";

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

export struct ObjectTrack {
	name: string;
	target: NodeId3D;
}

// LinearAnimation's per-object `frames`, stored track-major in one table:
// `keys[track * frameCount + frame]`. The table is shared: every instance reads its clip's.
export struct ObjectAnimation {
	clock: AnimationClock;
	tracks: Vec<ObjectTrack>;
	keys: Transform3D[];
	instance: boolean;
	bound: boolean;
	synced: KeyPair;
	hasSynced: boolean;
}

export interface MeshFrameAnimation {
	readonly context: DrawContext;
	clock: AnimationClock;
	name: string;
	target: NodeId3D;
	meshes: Vec<MeshId>;
	bound: boolean;
	shown: MeshId;
	closed: boolean;
}

const UNBOUND: NodeId3D = NO_NODE_ID;
const PLAYING_EPSILON: float64 = 0.000001;
const HOLD_FIRST: KeyPair = { first: 0, second: 0, weight: 0.0 };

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

// LinearAnimation.sync's blend: translation and scale as `f1 * k1 + f2 * k2`, rotation by
// nearest-hemisphere lerp then normalize.
export function blendTo(this a: Transform3D, b: Transform3D, weight: float32): Transform3D {
	const keep: float32 = 1.0 - weight;
	return {
		position: vec3(
			a.position.x * keep + b.position.x * weight,
			a.position.y * keep + b.position.y * weight,
			a.position.z * keep + b.position.z * weight,
		),
		rotation: a.rotation.nlerp(b.rotation, weight),
		scale: vec3(
			a.scale.x * keep + b.scale.x * weight,
			a.scale.y * keep + b.scale.y * weight,
			a.scale.z * keep + b.scale.z * weight,
		),
	};
}

export function forClock(this typeof ObjectAnimation, clock: AnimationClock): ObjectAnimation {
	return {
		clock: clock,
		tracks: [],
		keys: [],
		instance: false,
		bound: false,
		synced: HOLD_FIRST,
		hasSynced: false,
	};
}

export function addTrack(
	ref animation: ObjectAnimation,
	name: string,
	keys: Readonly<Span<Transform3D>>,
): Result<int32, AnimationError> {
	if (animation.instance) { return Result.err(AnimationError.Instance); }
	if (animation.clock.frameCount < 1) { return Result.err(AnimationError.NoFrames); }
	if ((keys.length as int32) != animation.clock.frameCount) {
		return Result.err(AnimationError.TrackLength);
	}
	for (const key of keys) { animation.keys.push(key); }
	animation.tracks.push({ name: name, target: UNBOUND });
	animation.bound = false;
	return Result.ok((animation.tracks.length as int32) - 1);
}

// Animation.bind: each track's object by name under `base`. Heaps drops a track whose object is
// missing and plays the rest; this refuses and keeps the previous binding whole.
// PENDING3D: anim-missing-target-refused
export function bindTracks(
	ref animation: ObjectAnimation,
	scene: Scene3D,
	base: NodeId3D,
): Result<int32, AnimationError> {
	scene.requireOpen("bindTracks");
	scene.requireOwn(base, "bindTracks");
	if (!scene.isLive(base)) { return Result.err(AnimationError.StaleTarget); }
	const count: int32 = animation.tracks.length as int32;
	let found: Vec<NodeId3D> = [];
	for (let i = 0; i < count; i++) {
		const named: Result<NodeId3D, SceneError> =
			scene.findByName(base, animation.tracks[i].name);
		if (!named.ok) { return Result.err(AnimationError.TargetNotFound); }
		found.push(named.value);
	}
	for (let i = 0; i < count; i++) { animation.tracks[i].target = found[i]; }
	animation.bound = true;
	animation.hasSynced = false;
	return Result.ok(count);
}

// Animation.createInstance: the clip's clock and tracks bound under `base`, reading the clip's
// keys in place.
export function createInstance(
	this clip: ObjectAnimation,
	scene: Scene3D,
	base: NodeId3D,
): Result<ObjectAnimation, AnimationError> {
	let tracks: Vec<ObjectTrack> = [];
	for (const track of clip.tracks) { tracks.push({ name: track.name, target: UNBOUND }); }
	let instance: ObjectAnimation = {
		clock: clip.clock,
		tracks: tracks,
		keys: clip.keys,
		instance: true,
		bound: false,
		synced: HOLD_FIRST,
		hasSynced: false,
	};
	const _bound: int32 = try bindTracks(instance, scene, base);
	return Result.ok(instance);
}

// After something other than this animation wrote one of its nodes, the next sync must write
// again even if the sampled keys have not moved.
export function forgetSync(ref animation: ObjectAnimation): void {
	animation.hasSynced = false;
}

// LinearAnimation.sync. The pose replaces the node's local transform, as a glTF channel does;
// Heaps prepends it through `defaultTransform`. PENDING3D: anim-pose-replaces-local
export function syncPose(
	ref animation: ObjectAnimation,
	scene: Scene3D,
): Result<int32, AnimationError> {
	scene.requireOpen("syncPose");
	if (!animation.bound) { return Result.err(AnimationError.NotBound); }
	if (animation.clock.frameCount < 1) { return Result.err(AnimationError.NoFrames); }
	const count: int32 = animation.tracks.length as int32;
	for (let track = 0; track < count; track++) {
		scene.requireOwn(animation.tracks[track].target, "syncPose");
		if (!scene.isLive(animation.tracks[track].target)) {
			return Result.err(AnimationError.StaleTarget);
		}
	}
	const pair: KeyPair = animation.clock.keys();
	if (animation.hasSynced && pair.samePair(animation.synced)) { return Result.ok(0); }
	const frames: int32 = animation.clock.frameCount;
	for (let track = 0; track < count; track++) {
		const base: int32 = track * frames;
		const pose: Transform3D = animation.keys[base + pair.first].blendTo(
			animation.keys[base + pair.second],
			pair.weight,
		);
		setAnimatedLocal(scene, animation.tracks[track].target, pose);
	}
	animation.synced = pair;
	animation.hasSynced = true;
	return Result.ok(count);
}

// Vertex-baked frames only step: blending two of them would mean writing vertices into a live
// buffer every frame, and each frame is instead its own uploaded mesh. The animation holds every
// frame, the ones off screen too, with a pin (draw.ms pinMesh), until closeMeshFrames.
export function forMeshes(
	this typeof MeshFrameAnimation,
	context: DrawContext,
	clock: AnimationClock,
	name: string,
	meshes: Readonly<Span<MeshId>>,
): Result<MeshFrameAnimation, AnimationError> {
	context.requireOpen("forMeshes");
	if (clock.interpolation != Interpolation.Step) {
		return Result.err(AnimationError.InterpolatedMeshFrames);
	}
	if (clock.frameCount < 1) { return Result.err(AnimationError.NoFrames); }
	if ((meshes.length as int32) != clock.frameCount) {
		return Result.err(AnimationError.TrackLength);
	}
	for (const mesh of meshes) {
		if (!context.hasMesh(mesh)) {
			const issued: boolean = context.issuedMesh(mesh);
			return Result.err(issued ? AnimationError.BadMesh : AnimationError.ForeignMesh);
		}
	}
	let kept: Vec<MeshId> = [];
	for (const mesh of meshes) {
		const pinned: Result<int32, HandleError> = pinMesh(context, mesh);
		if (!pinned.ok) { unreachable; }
		kept.push(mesh);
	}
	return Result.ok({
		context: context,
		clock: clock,
		name: name,
		target: UNBOUND,
		meshes: kept,
		bound: false,
		shown: NO_MESH,
		closed: false,
	});
}

// The animation unpins its frames and holds none after; the node keeps the one it shows. A freed
// frame holds no pin.
export function closeMeshFrames(animation: MeshFrameAnimation): void {
	if (animation.closed) { stopOnClosed("closeMeshFrames"); }
	if (passState() != PassState.None) {
		console.log("void3d: closeMeshFrames with a pass open; endPass ends it");
		unreachable;
	}
	const context: DrawContext = animation.context;
	let covered: boolean = true;
	for (const mesh of animation.meshes) {
		if (!tallyMeshPin(context, mesh)) { covered = false; }
	}
	for (const mesh of animation.meshes) { clearMeshTally(context, mesh); }
	if (!covered) {
		console.log("void3d: closeMeshFrames found a frame's pin taken through the context");
		unreachable;
	}
	for (const mesh of animation.meshes) {
		if (context.hasMesh(mesh) && !unpinMesh(context, mesh).ok) { unreachable; }
	}
	while ((animation.meshes.length as int32) > 0) { animation.meshes.pop(); }
	animation.closed = true;
}

export function isClosed(this animation: MeshFrameAnimation): boolean {
	return animation.closed;
}

function stopOnClosed(call: string): void {
	console.log(`void3d: ${call} on mesh frames that were closed`);
	unreachable;
}

function requirePaired(animation: MeshFrameAnimation, scene: Scene3D, call: string): void {
	if (animation.closed) { stopOnClosed(call); }
	scene.requireOpen(call);
	if (animation.context.serial != scene.context.serial) { stopOnUnpaired(call); }
}

function stopOnUnpaired(call: string): void {
	console.log(`void3d: ${call} pairs mesh frames with a scene of another context`);
	unreachable;
}

export function bindMeshFrames(
	animation: MeshFrameAnimation,
	scene: Scene3D,
	base: NodeId3D,
): Result<int32, AnimationError> {
	requirePaired(animation, scene, "bindMeshFrames");
	scene.requireOwn(base, "bindMeshFrames");
	if (!scene.isLive(base)) { return Result.err(AnimationError.StaleTarget); }
	const found: Result<NodeId3D, SceneError> = scene.findByName(base, animation.name);
	if (!found.ok) { return Result.err(AnimationError.TargetNotFound); }
	if (scene.nodes[found.value.index].kind != NodeKind.Mesh) {
		return Result.err(AnimationError.NotAMeshNode);
	}
	animation.target = found.value;
	animation.bound = true;
	animation.shown = NO_MESH;
	return Result.ok(found.value.index);
}

function stopOnFrameError(error: SceneError): AnimationError {
	console.log(`void3d: syncMeshFrame got ${error.toString()} from setMeshOf`);
	unreachable;
}

function frameError(error: SceneError): AnimationError {
	return match (error) {
		SceneError.StaleMesh => AnimationError.StaleMesh,
		SceneError.ForeignMesh => AnimationError.ForeignMesh,
		SceneError.StaleNode | SceneError.NodeNotFound | SceneError.StaleMaterial |
			SceneError.ForeignMaterial | SceneError.DetachedNode | SceneError.ForeignSkin |
			SceneError.SkinPalette | SceneError.SkinMesh | SceneError.DrawRange |
			SceneError.MeshLod =>
				stopOnFrameError(error),
	};
}

// Returns 1 when the node was given a new mesh, 0 when the frame it shows is still current.
export function syncMeshFrame(
	animation: MeshFrameAnimation,
	scene: Scene3D,
): Result<int32, AnimationError> {
	requirePaired(animation, scene, "syncMeshFrame");
	if (!animation.bound) { return Result.err(AnimationError.NotBound); }
	if ((animation.meshes.length as int32) < 1) { return Result.err(AnimationError.NoFrames); }
	scene.requireOwn(animation.target, "syncMeshFrame");
	if (!scene.isLive(animation.target)) { return Result.err(AnimationError.StaleTarget); }
	const mesh: MeshId = animation.meshes[animation.clock.keys().first];
	if (mesh == animation.shown) { return Result.ok(0); }
	const swapped: Result<int32, SceneError> = setMeshOf(scene, animation.target, mesh);
	if (!swapped.ok) {
		return Result.err(frameError(swapped.error));
	}
	animation.shown = mesh;
	return Result.ok(1);
}

// Baked frames of one mesh share its topology: every frame has frame 0's vertex count and
// exactly its indices, so a frame swap moves vertices and never changes which triangles exist.
export function checkBakedFrames(frames: Readonly<Span<MeshData>>): Result<int32, AnimationError> {
	const count: int32 = frames.length as int32;
	if (count < 1) { return Result.err(AnimationError.NoFrames); }
	if (!frames[0].validIndices()) { return Result.err(AnimationError.FrameTopology); }
	const vertices: int32 = frames[0].vertexCount();
	const indices: int32 = frames[0].indexCount();
	if (vertices == 0) { return Result.err(AnimationError.FrameTopology); }
	for (let frame = 1; frame < count; frame++) {
		if (!frames[frame].validIndices() || frames[frame].vertexCount() != vertices ||
			frames[frame].indexCount() != indices) {
			return Result.err(AnimationError.FrameTopology);
		}
		for (let i = 0; i < indices; i++) {
			if (frames[frame].indexAt(i) != frames[0].indexAt(i)) {
				return Result.err(AnimationError.FrameTopology);
			}
		}
	}
	return Result.ok(count);
}

// The caller holds each frame once. When one upload is refused, the frames already added are
// released and none is kept.
export function addBakedFrames(
	context: DrawContext,
	frames: Readonly<Span<MeshData>>,
): Result<Vec<MeshId>, AnimationError> {
	const count: int32 = try checkBakedFrames(frames);
	let added: Vec<MeshId> = [];
	for (let frame = 0; frame < count; frame++) {
		const uploaded: Result<MeshId, MeshUploadError> =
			addMeshData(context, frames[frame].copy());
		if (!uploaded.ok) {
			for (const mesh of added) {
				const _left: Result<int32, HandleError> = releaseMesh(context, mesh);
			}
			return Result.err(AnimationError.UploadRefused);
		}
		added.push(uploaded.value);
	}
	return Result.ok(added);
}
