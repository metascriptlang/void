import { vec3, eulerQuat } from "../math/math3d";
import { DrawContext } from "../void3d/draw";
import {
	Scene3D, NodeId3D, Transform3D, addGroup, setName, setLocal, remove, setRetargetAnim,
} from "../void3d/scene";
import {
	AnimationClock, AnimationError, Interpolation, ObjectAnimation, addTrack, bindTracks,
	syncPose, createInstance,
} from "../void3d/animation";
import { GltfCurve, GltfCurvePath, GltfCurveMode, GltfPoseTrack } from "../void3d/gltfCurve";
import { GltfPose, GltfPoseError, bind, bindByName, samplePose } from "../void3d/gltfPose";
import { approx } from "./helpers";

function clockOf(frames: int32): AnimationClock {
	const made = AnimationClock.forFrames(frames, 1.0, Interpolation.Linear);
	if (!made.ok) { unreachable; }
	return made.value;
}

function named(scene: Scene3D, parent: NodeId3D, name: string): NodeId3D {
	const added: NodeId3D = addGroup(scene, parent, Transform3D.identity());
	setName(scene, added, name);
	return added;
}

function slide(x: float32): Transform3D {
	return Transform3D.fromTranslation(vec3(x, 0.0, 0.0));
}

function localOf(scene: Scene3D, id: NodeId3D): Transform3D {
	return scene.nodes[id.index].local;
}

function walkClip(joint: string): ObjectAnimation {
	let clip: ObjectAnimation = ObjectAnimation.forClock(clockOf(3));
	const keys: Vec<Transform3D> = [slide(0.0), slide(2.0), slide(4.0)];
	if (!addTrack(clip, joint, keys).ok) { unreachable; }
	return clip;
}

test "two instances of one clip play on two hierarchies at their own frames" {
	let scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const first: NodeId3D = named(scene, scene.rootId(), "first");
	const firstArm: NodeId3D = named(scene, first, "arm");
	const second: NodeId3D = named(scene, scene.rootId(), "second");
	const secondArm: NodeId3D = named(scene, second, "arm");
	const clip: ObjectAnimation = walkClip("arm");
	const a = clip.createInstance(scene, first);
	const b = clip.createInstance(scene, second);
	assert a.ok && b.ok;
	if (!a.ok || !b.ok) { return; }
	let one: ObjectAnimation = a.value;
	let two: ObjectAnimation = b.value;
	assert !clip.bound && one.bound && two.bound;
	one.clock.frame = 0.5;
	two.clock.frame = 1.5;
	assert syncPose(one, scene).ok && syncPose(two, scene).ok;
	assert approx(localOf(scene, firstArm).position.x, 1.0);
	assert approx(localOf(scene, secondArm).position.x, 3.0);
	assert clip.clock.frame == 0.0;
}

test "instances share the clip's keys and refuse a track of their own" {
	let scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const arm: NodeId3D = named(scene, scene.rootId(), "arm");
	let clip: ObjectAnimation = walkClip("arm");
	const made = clip.createInstance(scene, scene.rootId());
	assert made.ok;
	if (!made.ok) { return; }
	let instance: ObjectAnimation = made.value;
	clip.keys[0] = slide(9.0);
	assert syncPose(instance, scene).ok;
	assert approx(localOf(scene, arm).position.x, 9.0);
	const own = addTrack(instance, "arm", [slide(0.0), slide(0.0), slide(0.0)]);
	assert !own.ok && own.error == AnimationError.Instance;
	const empty: NodeId3D = named(scene, scene.rootId(), "empty");
	const missing = clip.createInstance(scene, empty);
	assert !missing.ok && missing.error == AnimationError.TargetNotFound;
}

function translationCurve(): GltfCurve {
	const made = GltfCurve.forValues(
		GltfCurvePath.Translation, GltfCurveMode.Linear, [0.0, 1.0],
		[0.0, 0.0, 0.0, 4.0, 0.0, 0.0],
	);
	if (!made.ok) { unreachable; }
	return made.value;
}

function rotationCurve(): GltfCurve {
	const half: float32 = 0.70710678;
	const made = GltfCurve.forValues(
		GltfCurvePath.Rotation, GltfCurveMode.Linear, [0.0, 1.0],
		[0.0, 0.0, 0.0, 1.0, 0.0, half, 0.0, half],
	);
	if (!made.ok) { unreachable; }
	return made.value;
}

test "bound glTF poses read one curve's keys, not a copy each" {
	let scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const left: NodeId3D = named(scene, scene.rootId(), "hip");
	const right: NodeId3D = named(scene, scene.rootId(), "hip");
	let curve: GltfCurve = translationCurve();
	const tracks: Vec<GltfPoseTrack> = [{ sourceNode: 0, curve: curve }];
	const a = GltfPose.bind(scene, [left], tracks);
	const b = GltfPose.bind(scene, [right], tracks);
	assert a.ok && b.ok;
	if (!a.ok || !b.ok) { return; }
	curve.values[3] = 8.0;
	assert a.value.samplePose(1.0).ok && b.value.samplePose(0.5).ok;
	assert approx(localOf(scene, left).position.x, 8.0);
	assert approx(localOf(scene, right).position.x, 4.0);
}

test "a clip binds by its source node names onto another file's hierarchy" {
	let scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const other: NodeId3D = named(scene, scene.rootId(), "other");
	const spine: NodeId3D = named(scene, other, "spine");
	const hip: NodeId3D = named(scene, spine, "hip");
	const tracks: Vec<GltfPoseTrack> = [
		{ sourceNode: 2, curve: translationCurve() }, { sourceNode: 0, curve: rotationCurve() },
	];
	const names: Vec<string> = ["spine", "unanimated", "hip"];
	const made = GltfPose.bindByName(scene, other, names, tracks);
	assert made.ok;
	if (!made.ok) { return; }
	assert made.value.samplePose(1.0).ok;
	assert approx(localOf(scene, hip).position.x, 4.0);
	assert approx(localOf(scene, spine).rotation.y, 0.70710678);
	const missing = GltfPose.bindByName(scene, other, ["spine", "unanimated", "tail"], tracks);
	assert !missing.ok && missing.error == GltfPoseError.Target;
	const short = GltfPose.bindByName(scene, other, ["spine"], tracks);
	assert !short.ok && short.error == GltfPoseError.Target;
}

test "a retargeted joint keeps its rest translation and takes the clip's rotation" {
	let scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const tall: NodeId3D = named(scene, scene.rootId(), "hip");
	const control: NodeId3D = named(scene, scene.rootId(), "hip");
	setLocal(scene, tall, slide(7.0));
	setLocal(scene, control, slide(7.0));
	setRetargetAnim(scene, tall, true);
	setLocal(scene, tall, slide(5.0));
	const tracks: Vec<GltfPoseTrack> = [
		{ sourceNode: 0, curve: translationCurve() }, { sourceNode: 0, curve: rotationCurve() },
	];
	const retargeted = GltfPose.bind(scene, [tall], tracks);
	const plain = GltfPose.bind(scene, [control], tracks);
	assert retargeted.ok && plain.ok;
	if (!retargeted.ok || !plain.ok) { return; }
	assert retargeted.value.samplePose(1.0).ok && plain.value.samplePose(1.0).ok;
	assert approx(localOf(scene, tall).position.x, 7.0);
	assert approx(localOf(scene, tall).rotation.y, 0.70710678);
	assert approx(localOf(scene, control).position.x, 4.0);
	let clip: ObjectAnimation = walkClip("hip");
	const made = clip.createInstance(scene, tall);
	assert made.ok;
	if (!made.ok) { return; }
	let instance: ObjectAnimation = made.value;
	instance.clock.frame = 2.0;
	assert syncPose(instance, scene).ok;
	assert approx(localOf(scene, tall).position.x, 7.0);
	setRetargetAnim(scene, tall, false);
	assert plain.value.samplePose(0.5).ok && retargeted.value.samplePose(0.5).ok;
	assert approx(localOf(scene, tall).position.x, 2.0);
}

test "a removed joint's slot comes back without its retarget" {
	let scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const joint: NodeId3D = named(scene, scene.rootId(), "hip");
	setLocal(scene, joint, slide(7.0));
	setRetargetAnim(scene, joint, true);
	const _gone: int32 = remove(scene, joint);
	const again: NodeId3D = named(scene, scene.rootId(), "hip");
	assert again.index == joint.index;
	const made = GltfPose.bind(scene, [again], [{ sourceNode: 0, curve: translationCurve() }]);
	assert made.ok;
	if (!made.ok) { return; }
	assert made.value.samplePose(1.0).ok;
	assert approx(localOf(scene, again).position.x, 4.0);
}

test "a retargeted joint also keeps its rest translation under a clip of the object path" {
	let scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const arm: NodeId3D = named(scene, scene.rootId(), "arm");
	setLocal(scene, arm, { ...slide(3.0), rotation: eulerQuat(0.0, 0.5, 0.0) });
	setRetargetAnim(scene, arm, true);
	let clip: ObjectAnimation = ObjectAnimation.forClock(clockOf(2));
	const turned: Transform3D = { ...slide(6.0), rotation: eulerQuat(0.0, 1.0, 0.0) };
	if (!addTrack(clip, "arm", [turned, turned]).ok) { unreachable; }
	if (!bindTracks(clip, scene, scene.rootId()).ok) { unreachable; }
	assert syncPose(clip, scene).ok;
	assert approx(localOf(scene, arm).position.x, 3.0);
	assert approx(localOf(scene, arm).rotation.y, turned.rotation.y);
}
