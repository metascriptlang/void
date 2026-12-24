import { Vec4, vec3 } from "../math/math3d";
import {
	GltfCurveMode, GltfCurvePath, GltfPoseTrack, KeySpan, sample, sampleIn, spanAt, valueIn,
} from "./gltfCurve";
export { GltfPoseTrack } from "./gltfCurve";
import {
	Scene3D, NodeId3D, Transform3D, SceneError, isLive, findByName, setAnimatedLocal,
} from "./scene";
import { poseRow } from "./scene/placement";
import {
	AnimationRestTarget, AnimationChildSample, AnimationCompose, AnimationTrsSample,
	AnimationComponent, stageSmoothCompose, stageExclusiveCompose, checkedTargets, checkedRests,
} from "./animationCompose";

export enum GltfPoseError {
	Shape,
	Target,
	DuplicateTrack,
	Curve,
	Compose,
}

export interface GltfPose {
	readonly scene: Scene3D;
	nodes: Vec<NodeId3D>;
	readonly tracks: Vec<GltfPoseTrack>;
	// The source nodes the tracks move, ascending, and the place among them of each track's own.
	animated: Vec<int32>;
	trackSlot: Vec<int32>;
	// The first track whose key times each track's equal.
	trackTimes: Vec<int32>;
	trackTarget: Vec<int32>;
	boundSources: Vec<int32>;
	bindingsBuilt: int32;
	seeded: Vec<AnimationTrsSample>;
}

function duplicatesEarlier(tracks: Readonly<Span<GltfPoseTrack>>, index: int32): boolean {
	for (let previous = 0; previous < index; previous++) {
		if (tracks[previous].sourceNode == tracks[index].sourceNode &&
			tracks[previous].curve.path == tracks[index].curve.path) {
			return true;
		}
	}
	return false;
}

function animatedComponent(path: GltfCurvePath): AnimationComponent {
	return match (path) {
		GltfCurvePath.Translation => AnimationComponent.Translation,
		GltfCurvePath.Rotation => AnimationComponent.Rotation,
		GltfCurvePath.Scale => AnimationComponent.Scale,
	};
}

function firstWithTimes(
	tracks: Readonly<Span<GltfPoseTrack>>,
	times: Readonly<Span<float32>>,
): int32 {
	for (let i = 0; i < tracks.length; i++) {
		const other: Readonly<Span<float32>> = tracks[i].curve.times;
		let same: boolean = other.length == times.length;
		for (let key = 0; same && key < times.length; key++) { same = other[key] == times[key]; }
		if (same) { return i as int32; }
	}
	unreachable;
}

const NO_VALUE: Vec4 = { x: NaN, y: NaN, z: NaN, w: NaN };

// A track's value: bind sampled its curve, so the shape holds. The caller refuses one that is not
// finite, for a whole pose at once.
@inline function trackValue(track: Readonly<GltfPoseTrack>, span: KeySpan): Vec4 {
	if (track.curve.mode != GltfCurveMode.CubicSpline) { return track.curve.valueIn(span); }
	const sampled = track.curve.sampleIn(span);
	return sampled.ok ? sampled.value : NO_VALUE;
}

@inline function sum(value: Vec4): float64 {
	return (value.x as float64) + (value.y as float64) + (value.z as float64) + (value.w as float64);
}

@inline function applySample(ref local: Transform3D, path: GltfCurvePath, value: Vec4): void {
	match (path) {
		GltfCurvePath.Translation => { local.position = vec3(value.x, value.y, value.z); },
		GltfCurvePath.Rotation => {
			local.rotation = { x: value.x, y: value.y, z: value.z, w: value.w };
		},
		GltfCurvePath.Scale => { local.scale = vec3(value.x, value.y, value.z); },
	};
}

function committed(this compose: Readonly<AnimationCompose>, pose: GltfPose): int32 {
	for (let i = 0; i < compose.targets.length; i++) {
		setAnimatedLocal(
			pose.scene, pose.nodes[compose.targets[i].sourceNode], compose.output[i].value,
		);
	}
	return compose.targets.length as int32;
}

function boundTrackTargets(
	this pose: GltfPose,
	targets: Readonly<Span<AnimationRestTarget>>,
): Result<void, GltfPoseError> {
	if (pose.trackTarget.length == pose.tracks.length &&
		pose.boundSources.length == targets.length) {
		let same = true;
		for (let i = 0; i < targets.length; i++) {
			if (pose.boundSources[i] != targets[i].sourceNode) { same = false; break; }
		}
		if (same) {
			if (!checkedRests(targets).ok) { return Result.err(GltfPoseError.Compose); }
			return Result.ok(null);
		}
	}
	pose.trackTarget = [];
	pose.boundSources = [];
	if (!checkedTargets(targets).ok) { return Result.err(GltfPoseError.Compose); }
	let resolved: Vec<int32> = [];
	for (let i = 0; i < pose.tracks.length; i++) {
		let found: int32 = -1;
		for (let target = 0; target < targets.length; target++) {
			if (targets[target].sourceNode == pose.tracks[i].sourceNode) {
				found = target as int32;
				break;
			}
		}
		if (found < 0) { return Result.err(GltfPoseError.Target); }
		resolved.push(found);
	}
	for (let i = 0; i < targets.length; i++) { pose.boundSources.push(targets[i].sourceNode); }
	pose.trackTarget = resolved;
	pose.bindingsBuilt++;
	return Result.ok(null);
}

export function stageTrsChild(
	this pose: GltfPose,
	targets: Readonly<Span<AnimationRestTarget>>,
	seconds: float64,
): Result<AnimationChildSample, GltfPoseError> {
	let child: AnimationChildSample = { seconds: seconds, samples: [] };
	const _staged = try pose.stageTrsChildInto(targets, seconds, child);
	return Result.ok(move child);
}

// stageTrsChild into a child the caller keeps from frame to frame: its samples are refilled in
// place, so a crossfade allocates nothing once each child has held its largest pose.
export function stageTrsChildInto(
	this pose: GltfPose,
	targets: Readonly<Span<AnimationRestTarget>>,
	seconds: float64,
	ref child: AnimationChildSample,
): Result<void, GltfPoseError> {
	if (!Number.isFinite(seconds)) { return Result.err(GltfPoseError.Curve); }
	if (targets.length > 0x7fffffff || pose.nodes.length > 0x7fffffff ||
		pose.tracks.length > 0x7fffffff) {
		return Result.err(GltfPoseError.Shape);
	}
	if (pose.scene.closed) { return Result.err(GltfPoseError.Target); }
	for (const target of targets) {
		if (target.sourceNode < 0 || target.sourceNode >= pose.nodes.length ||
			!pose.scene.isLive(pose.nodes[target.sourceNode])) {
			return Result.err(GltfPoseError.Target);
		}
	}
	const bound = pose.boundTrackTargets(targets);
	if (!bound.ok) { return Result.err(bound.error); }
	for (let i = 0; i < targets.length; i++) {
		const seed: AnimationTrsSample = {
			sourceNode: targets[i].sourceNode,
			value: targets[i].rest,
			present: 0 as BitSet<AnimationComponent>,
		};
		if (i < pose.seeded.length) { pose.seeded[i] = seed; } else { pose.seeded.push(seed); }
	}
	while (pose.seeded.length > targets.length) { pose.seeded.pop(); }
	let times: int32 = -1;
	let span: KeySpan = { left: 0, onKey: true, u: 0.0, duration: 0.0 };
	let total: float64 = 0.0;
	for (let i = 0; i < pose.tracks.length; i++) {
		if (pose.trackTimes[i] != times) {
			times = pose.trackTimes[i];
			const found = spanAt(pose.tracks[i].curve.times, seconds);
			if (!found.ok) { return Result.err(GltfPoseError.Curve); }
			span = found.value;
		}
		const value: Vec4 = trackValue(pose.tracks[i], span);
		total += sum(value);
		const path = pose.tracks[i].curve.path;
		const index: int32 = pose.trackTarget[i];
		applySample(pose.seeded[index].value, path, value);
		pose.seeded[index].present = pose.seeded[index].present.incl(animatedComponent(path));
	}
	if (!Number.isFinite(total)) { return Result.err(GltfPoseError.Curve); }
	child.seconds = seconds;
	child.samples.length = 0;
	for (let i = 0; i < pose.seeded.length; i++) {
		if (pose.seeded[i].present != (0 as BitSet<AnimationComponent>)) {
			child.samples.push(pose.seeded[i]);
		}
	}
	return Result.ok(null);
}

function checkedTrsOwners(
	this first: GltfPose,
	second: GltfPose,
	targets: Readonly<Span<AnimationRestTarget>>,
): Result<void, GltfPoseError> {
	if (first.scene.closed || second.scene.closed || first.scene.serial != second.scene.serial) {
		return Result.err(GltfPoseError.Target);
	}
	for (const target of targets) {
		const source: int32 = target.sourceNode;
		if (source < 0 || source >= first.nodes.length || source >= second.nodes.length) {
			return Result.err(GltfPoseError.Target);
		}
		const firstId = first.nodes[source];
		const secondId = second.nodes[source];
		if (firstId.scene != secondId.scene || firstId.index != secondId.index ||
			firstId.generation != secondId.generation ||
			!first.scene.isLive(firstId) || !second.scene.isLive(secondId)) {
			return Result.err(GltfPoseError.Target);
		}
	}
	return Result.ok(null);
}

export function commitSmoothTrs(
	ref compose: AnimationCompose,
	first: GltfPose,
	second: GltfPose,
	firstSeconds: float64,
	secondSeconds: float64,
	weight: float32,
): Result<int32, GltfPoseError> {
	const owners = try first.checkedTrsOwners(second, compose.targets);
	const firstChild = try first.stageTrsChild(compose.targets, firstSeconds);
	const secondChild = try second.stageTrsChild(compose.targets, secondSeconds);
	const staged = stageSmoothCompose(compose, firstChild, secondChild, weight);
	if (!staged.ok) { return Result.err(GltfPoseError.Compose); }
	return Result.ok(compose.committed(first));
}

export function commitExclusiveTrs(
	ref compose: AnimationCompose,
	first: GltfPose,
	second: GltfPose,
	firstSeconds: float64,
	secondSeconds: float64,
	secondSources: Readonly<Span<int32>>,
): Result<int32, GltfPoseError> {
	const owners = try first.checkedTrsOwners(second, compose.targets);
	const firstChild = try first.stageTrsChild(compose.targets, firstSeconds);
	const secondChild = try second.stageTrsChild(compose.targets, secondSeconds);
	const staged = stageExclusiveCompose(compose, firstChild, secondChild, secondSources);
	if (!staged.ok) { return Result.err(GltfPoseError.Compose); }
	return Result.ok(compose.committed(first));
}

// The key times are compared here once: a curve whose times change is bound again.
export function bind(
	this typeof GltfPose,
	scene: Scene3D,
	nodes: Readonly<Span<NodeId3D>>,
	tracks: Readonly<Span<GltfPoseTrack>>,
): Result<GltfPose, GltfPoseError> {
	if (nodes.length > 0x7fffffff || tracks.length > 0x7fffffff) {
		return Result.err(GltfPoseError.Shape);
	}
	let owned: Vec<GltfPoseTrack> = [];
	for (let i = 0; i < tracks.length; i++) {
		const track = tracks[i];
		if (track.sourceNode < 0 || track.sourceNode >= nodes.length ||
			!scene.isLive(nodes[track.sourceNode])) { return Result.err(GltfPoseError.Target); }
		if (duplicatesEarlier(tracks, i as int32)) {
			return Result.err(GltfPoseError.DuplicateTrack);
		}
		const value = track.curve.sample(0.0);
		if (!value.ok) { return Result.err(GltfPoseError.Curve); }
		owned.push({ sourceNode: track.sourceNode, curve: track.curve });
	}
	let pose: GltfPose = {
		scene: scene, nodes: [], tracks: owned, animated: [], trackSlot: [], trackTimes: [],
		trackTarget: [], boundSources: [], bindingsBuilt: 0, seeded: [],
	};
	for (let node = 0; node < nodes.length; node++) {
		pose.nodes.push(nodes[node]);
		if (owned.some((track) => track.sourceNode == node)) { pose.animated.push(node as int32); }
	}
	for (const track of owned) {
		pose.trackSlot.push(pose.animated.indexOf(track.sourceNode) as int32);
		pose.trackTimes.push(firstWithTimes(owned, track.curve.times));
	}
	return Result.ok(pose);
}

// Animation.bind by object name: track `sourceNode` i drives the first node under `base` named
// `names[i]`, so a clip of one file plays on another file's hierarchy. A missing name is refused,
// as bindTracks refuses it.
export function bindByName(
	this typeof GltfPose,
	scene: Scene3D,
	base: NodeId3D,
	names: Readonly<Span<string>>,
	tracks: Readonly<Span<GltfPoseTrack>>,
): Result<GltfPose, GltfPoseError> {
	let nodes: Vec<NodeId3D> = [];
	for (let i = 0; i < names.length; i++) { nodes.push(base); }
	for (const track of tracks) {
		if (track.sourceNode < 0 || track.sourceNode >= names.length) {
			return Result.err(GltfPoseError.Target);
		}
		const found: Result<NodeId3D, SceneError> =
			scene.findByName(base, names[track.sourceNode]);
		if (!found.ok) { return Result.err(GltfPoseError.Target); }
		nodes[track.sourceNode] = found.value;
	}
	return GltfPose.bind(scene, nodes, tracks);
}

export function samplePose(this pose: GltfPose, seconds: float64): Result<int32, GltfPoseError> {
	const scene: Scene3D = pose.scene;
	const count: int64 = pose.tracks.length;
	if (pose.trackSlot.length != count || pose.trackTimes.length != count) {
		return Result.err(GltfPoseError.Shape);
	}
	while (scene.posedLocals.length < pose.animated.length) {
		scene.posedLocals.push(Transform3D.identity());
	}
	for (let slot = 0; slot < pose.animated.length; slot++) {
		const source: int32 = pose.animated[slot];
		if (source >= pose.nodes.length || !scene.isLive(pose.nodes[source])) {
			return Result.err(GltfPoseError.Target);
		}
		scene.posedLocals[slot] = scene.locals[pose.nodes[source].index];
	}
	let times: int32 = -1;
	let span: KeySpan = { left: 0, onKey: true, u: 0.0, duration: 0.0 };
	let total: float64 = 0.0;
	for (let i = 0; i < pose.tracks.length; i++) {
		if (pose.trackTimes[i] != times) {
			times = pose.trackTimes[i];
			const found = spanAt(pose.tracks[i].curve.times, seconds);
			if (!found.ok) { return Result.err(GltfPoseError.Curve); }
			span = found.value;
		}
		const value: Vec4 = trackValue(pose.tracks[i], span);
		total += sum(value);
		applySample(scene.posedLocals[pose.trackSlot[i]], pose.tracks[i].curve.path, value);
	}
	if (!Number.isFinite(total)) { return Result.err(GltfPoseError.Curve); }
	for (let slot = 0; slot < pose.animated.length; slot++) {
		poseRow(scene, pose.nodes[pose.animated[slot]].index, scene.posedLocals[slot]);
	}
	return Result.ok(pose.animated.length as int32);
}
