import { Vec4, Vec3, Quat, vec3, axisAngle } from "../../src/math/math3d";
import { GltfData } from "../../src/void3d/gltf";
import { GltfCurvePath, sample } from "../../src/void3d/gltfCurve";
import { DrawContext } from "../../src/void3d/draw";
import {
	Scene3D, NodeId3D, Transform3D, addGroup, closeScene, setName, setAnimatedLocal,
} from "../../src/void3d/scene";
import {
	AnimationClock, Interpolation, ObjectAnimation, addTrack, createInstance, syncPose, update,
} from "../../src/void3d/animation";
import { VoidClock } from "../../src/motion/clock";
import { VoidBindings } from "../../src/motion/bindings";
import { MotionDocument, MotionKeyframe, MotionTrack, MotionValue, ValueKind, linearKeyframe, numberValue } from "pulse/src/document";
import { MotionBinding, MotionPlayer, motionOptions } from "pulse/src/player";
import { MotionTarget } from "pulse/src/target";

export const POSE_TOLERANCE: float64 = 0.01;
export const SAMPLING: float64 = 30.0;

export struct Skeleton {
	parents: Vec<int32>;
	rests: Vec<Transform3D>;
}

export struct BakedClip {
	joints: Vec<int32>;
	frames: int32;
	keys: Vec<Vec<Transform3D>>;
}

export function skeletonOf(data: Readonly<GltfData>): Skeleton {
	let parents: Vec<int32> = [];
	let rests: Vec<Transform3D> = [];
	for (let i = 0; i < data.nodes.length; i++) {
		parents.push(-1);
		const local = data.nodes[i].local;
		rests.push({ position: local.position, rotation: local.rotation, scale: local.scale });
	}
	for (let i = 0; i < data.nodes.length; i++) {
		for (const child of data.nodes[i].children) { parents[child] = i as int32; }
	}
	return { parents: parents, rests: rests };
}

function addJoint(
	scene: Scene3D, base: NodeId3D, sk: Skeleton, ref made: Vec<NodeId3D | null>, index: int32,
): NodeId3D {
	const done = made[index];
	if (done !== null) { return done; }
	const parent: int32 = sk.parents[index];
	const under: NodeId3D = parent < 0 ? base : addJoint(scene, base, sk, made, parent);
	const id: NodeId3D = addGroup(scene, under, sk.rests[index]);
	setName(scene, id, "j" + index.toString());
	made[index] = id;
	return id;
}

export function addSkeleton(scene: Scene3D, base: NodeId3D, sk: Skeleton): Vec<NodeId3D> {
	let made: Vec<NodeId3D | null> = [];
	for (let i = 0; i < sk.parents.length; i++) { made.push(null); }
	let ids: Vec<NodeId3D> = [];
	for (let i = 0; i < sk.parents.length; i++) { ids.push(addJoint(scene, base, sk, made, i as int32)); }
	return ids;
}

function withSample(local: Transform3D, path: GltfCurvePath, value: Vec4): Transform3D {
	return match (path) {
		GltfCurvePath.Translation => ({ ...local, position: vec3(value.x, value.y, value.z) }),
		GltfCurvePath.Rotation => ({ ...local, rotation: { x: value.x, y: value.y, z: value.z, w: value.w } }),
		GltfCurvePath.Scale => ({ ...local, scale: vec3(value.x, value.y, value.z) }),
	};
}

export function bakeClip(data: Readonly<GltfData>, sk: Skeleton, clip: int32): BakedClip {
	const tracks = data.animations[clip].tracks;
	let joints: Vec<int32> = [];
	let longest: float64 = 0.0;
	for (const track of tracks) {
		if (!joints.includes(track.sourceNode)) { joints.push(track.sourceNode); }
		const times = track.curve.times;
		const last: float64 = times[(times.length as int32) - 1] as float64;
		if (last > longest) { longest = last; }
	}
	const frames: int32 = Math.ceil(longest * SAMPLING) as int32;
	let keys: Vec<Vec<Transform3D>> = [];
	for (const joint of joints) {
		let column: Vec<Transform3D> = [];
		for (let f = 0; f < frames; f++) {
			let pose: Transform3D = sk.rests[joint];
			for (const track of tracks) {
				if (track.sourceNode != joint) { continue; }
				const sampled = track.curve.sample((f as float64) / SAMPLING);
				if (!sampled.ok) { console.log("pulseJoints: a curve refused its sample"); unreachable; }
				pose = withSample(pose, track.curve.path, sampled.value);
			}
			column.push(pose);
		}
		keys.push(column);
	}
	return { joints: joints, frames: frames, keys: keys };
}

export function syntheticSkeleton(count: int32): Skeleton {
	let parents: Vec<int32> = [];
	let rests: Vec<Transform3D> = [];
	for (let i = 0; i < count; i++) {
		parents.push(i - 1);
		rests.push({ ...Transform3D.identity(), position: vec3(0.0, 1.0, 0.0) });
	}
	return { parents: parents, rests: rests };
}

export function syntheticClip(joints: int32, frames: int32): BakedClip {
	let ids: Vec<int32> = [];
	let keys: Vec<Vec<Transform3D>> = [];
	for (let j = 0; j < joints; j++) {
		ids.push(j);
		let column: Vec<Transform3D> = [];
		for (let f = 0; f < frames; f++) {
			const phase: float32 = 6.2831855 * (f as float32) / (frames as float32) + (j as float32);
			const axis: Vec3 = vec3(Math.sin(phase) as float32 + 0.1, 1.0, Math.cos(phase) as float32);
			const s: float32 = 1.0 + 0.2 * (Math.sin(phase * 2.0) as float32);
			column.push({
				position: vec3(2.0 * (Math.sin(phase) as float32), 0.2 * (j as float32), 1.5 * (Math.cos(phase) as float32)),
				rotation: axisAngle(axis, 1.2 * (Math.sin(phase) as float32)),
				scale: vec3(s, 1.0, 2.0 - s),
			});
		}
		keys.push(column);
	}
	return { joints: ids, frames: frames, keys: keys };
}

export class SyncInstance {
	scene: Scene3D;
	root: NodeId3D;
	ids: Vec<NodeId3D>;
	animation: ObjectAnimation;

	constructor(scene: Scene3D, root: NodeId3D, ids: Vec<NodeId3D>, animation: ObjectAnimation) {
		this.scene = scene;
		this.root = root;
		this.ids = ids;
		this.animation = animation;
	}

	step(dt: float64): void {
		if (!update(this.animation.clock, dt).ok) { console.log("pulseJoints: a clock refused dt"); unreachable; }
		if (!syncPose(this.animation, this.scene).ok) { console.log("pulseJoints: syncPose refused"); unreachable; }
	}
}

function clipOf(baked: BakedClip): ObjectAnimation {
	const made = AnimationClock.forFrames(baked.frames, SAMPLING, Interpolation.Linear);
	if (!made.ok) { console.log("pulseJoints: the clock was refused"); unreachable; }
	let clip: ObjectAnimation = ObjectAnimation.forClock(made.value);
	for (let j = 0; j < baked.joints.length; j++) {
		if (!addTrack(clip, "j" + baked.joints[j].toString(), baked.keys[j]).ok) {
			console.log("pulseJoints: a track was refused");
			unreachable;
		}
	}
	return clip;
}

export function syncInstances(
	scene: Scene3D, sk: Skeleton, baked: BakedClip, count: int32,
): Vec<SyncInstance> {
	const clip: ObjectAnimation = clipOf(baked);
	let out: Vec<SyncInstance> = [];
	for (let i = 0; i < count; i++) {
		const root: NodeId3D = addGroup(scene, scene.rootId(), Transform3D.identity());
		const ids = addSkeleton(scene, root, sk);
		const made = clip.createInstance(scene, root);
		if (!made.ok) { console.log("pulseJoints: an instance was refused"); unreachable; }
		out.push(new SyncInstance(scene, root, ids, made.value));
	}
	return out;
}

const CHANNELS: Vec<string> = ["x", "y", "z", "qx", "qy", "qz", "qw", "scaleX", "scaleY", "scaleZ"];

function channelOf(t: Transform3D, channel: int32): float64 {
	return match (channel) {
		0 => t.position.x,
		1 => t.position.y,
		2 => t.position.z,
		3 => t.rotation.x,
		4 => t.rotation.y,
		5 => t.rotation.z,
		6 => t.rotation.w,
		7 => t.scale.x,
		8 => t.scale.y,
		_ => t.scale.z,
	};
}

function track(slot: string, channel: int32, baked: BakedClip, joint: int32): MotionTrack {
	let keyframes: MotionKeyframe[] = [];
	const frames: int32 = baked.frames;
	for (let f = 0; f <= frames; f++) {
		const source: int32 = f == frames ? 0 : f;
		keyframes.push(linearKeyframe(
			f.toString(), (f as float64) * 1000.0 / SAMPLING, channelOf(baked.keys[joint][source], channel),
		));
	}
	return { slot: slot, property: CHANNELS[channel], kind: ValueKind.Number, keyframes: keyframes };
}

export function pulseDocument(baked: BakedClip): MotionDocument {
	let tracks: MotionTrack[] = [];
	for (let j = 0; j < baked.joints.length; j++) {
		const slot: string = "j" + baked.joints[j].toString();
		for (let c = 0; c < 10; c++) { tracks.push(track(slot, c as int32, baked, j as int32)); }
	}
	return {
		version: 1,
		root: "main",
		clips: [{ id: "main", duration: (baked.frames as float64) * 1000.0 / SAMPLING, tracks: tracks, placements: [], labels: [] }],
	};
}

struct QuatBinding {
	scene: Scene3D;
	id: NodeId3D;
	channel: int32;
}

function writeQuat(b: QuatBinding, value: MotionValue): void {
	if (!b.scene.isLive(b.id)) { return; }
	const t: Transform3D = b.scene.nodes[b.id.index].local;
	const v: float32 = value.number as float32;
	switch (b.channel) {
		case 3: setAnimatedLocal(b.scene, b.id, { ...t, rotation: { ...t.rotation, x: v } }); break;
		case 4: setAnimatedLocal(b.scene, b.id, { ...t, rotation: { ...t.rotation, y: v } }); break;
		case 5: setAnimatedLocal(b.scene, b.id, { ...t, rotation: { ...t.rotation, z: v } }); break;
		default: setAnimatedLocal(b.scene, b.id, { ...t, rotation: { ...t.rotation, w: v } }); break;
	}
}

function readQuat(b: QuatBinding): MotionValue {
	return numberValue(channelOf(b.scene.nodes[b.id.index].local, b.channel));
}

function quatBinding(scene: Scene3D, id: NodeId3D, slot: string, channel: int32): MotionBinding {
	const b: QuatBinding = { scene: scene, id: id, channel: channel };
	return {
		slot: slot,
		property: CHANNELS[channel],
		write: (value: MotionValue): void => { writeQuat(b, value); },
		read: (): MotionValue => readQuat(b),
		target: new MotionTarget((): MotionValue => readQuat(b), (value: MotionValue): void => { writeQuat(b, value); }),
	};
}

export class PulseInstance {
	scene: Scene3D;
	root: NodeId3D;
	ids: Vec<NodeId3D>;
	player: MotionPlayer;

	constructor(scene: Scene3D, root: NodeId3D, ids: Vec<NodeId3D>, player: MotionPlayer) {
		this.scene = scene;
		this.root = root;
		this.ids = ids;
		this.player = player;
	}
}

export function pulseInstances(
	scene: Scene3D, sk: Skeleton, baked: BakedClip, clock: VoidClock, count: int32,
): Vec<PulseInstance> {
	const doc: MotionDocument = pulseDocument(baked);
	let out: Vec<PulseInstance> = [];
	for (let i = 0; i < count; i++) {
		const root: NodeId3D = addGroup(scene, scene.rootId(), Transform3D.identity());
		const ids = addSkeleton(scene, root, sk);
		const bindings = new VoidBindings();
		for (const joint of baked.joints) {
			const slot: string = "j" + joint.toString();
			bindings.object(slot, scene, ids[joint], ["x", "y", "z", "scaleX", "scaleY", "scaleZ"]);
			for (let c = 3; c < 7; c++) { bindings.bindings.push(quatBinding(scene, ids[joint], slot, c as int32)); }
		}
		let options = motionOptions(clock.clock);
		options.repeat = -1;
		out.push(new PulseInstance(scene, root, ids, new MotionPlayer(doc, bindings.bindings, options)));
	}
	return out;
}

function quatDeviation(a: Quat, b: Quat): float64 {
	let same: float64 = 0.0;
	let flipped: float64 = 0.0;
	same = Math.max(Math.max(Math.abs(a.x - b.x), Math.abs(a.y - b.y)), Math.max(Math.abs(a.z - b.z), Math.abs(a.w - b.w)));
	flipped = Math.max(Math.max(Math.abs(a.x + b.x), Math.abs(a.y + b.y)), Math.max(Math.abs(a.z + b.z), Math.abs(a.w + b.w)));
	return Math.min(same, flipped);
}

function vecDeviation(a: Vec3, b: Vec3): float64 {
	return Math.max(Math.max(Math.abs(a.x - b.x), Math.abs(a.y - b.y)), Math.abs(a.z - b.z));
}

export function poseDeviation(
	scene: Scene3D, a: Readonly<Span<NodeId3D>>, b: Readonly<Span<NodeId3D>>, joints: Readonly<Span<int32>>,
): float64 {
	let worst: float64 = 0.0;
	for (const joint of joints) {
		const x: Transform3D = scene.nodes[a[joint].index].local;
		const y: Transform3D = scene.nodes[b[joint].index].local;
		worst = Math.max(worst, vecDeviation(x.position, y.position));
		worst = Math.max(worst, vecDeviation(x.scale, y.scale));
		worst = Math.max(worst, quatDeviation(x.rotation, y.rotation));
	}
	return worst;
}

// Both drivers run `ticks` steps of `dt` seconds, Pulse started `shiftFrames` clip frames ahead;
// the answer is the worst joint-local deviation seen after any tick.
export function compareRuns(
	sk: Skeleton, baked: BakedClip, dt: float64, ticks: int32, shiftFrames: int32,
): float64 {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const clock = new VoidClock();
	const synced = syncInstances(scene, sk, baked, 1);
	const pulsed = pulseInstances(scene, sk, baked, clock, 1);
	if (shiftFrames != 0) { clock.tick((shiftFrames as float64) / SAMPLING); }
	let worst: float64 = 0.0;
	for (let t = 0; t < ticks; t++) {
		clock.tick(dt);
		synced[0].step(dt);
		worst = Math.max(worst, poseDeviation(scene, synced[0].ids, pulsed[0].ids, baked.joints));
	}
	pulsed[0].player.dispose();
	closeScene(scene);
	return worst;
}
