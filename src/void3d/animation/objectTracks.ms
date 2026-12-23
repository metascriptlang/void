import { vec3 } from "../../math/math3d";
import {
	Scene3D, NodeId3D, Transform3D, SceneError, NO_NODE_ID, setAnimatedLocal,
} from "../scene";
import { AnimationClock, AnimationError, HOLD_FIRST, KeyPair, keys, samePair } from "./clock";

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

const UNBOUND: NodeId3D = NO_NODE_ID;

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
