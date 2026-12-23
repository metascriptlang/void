import { approx } from "./helpers";
import { storedJoint } from "./drawHelpers";
import { identity, translation, Mat4, vec3 } from "../math/math3d";
import { DrawContext } from "../void3d/draw";
import {
	Scene3D, Transform3D, addGroup, rootId, setLocal, setAnimatedLocal, remove, attach, detach, syncWorld,
} from "../void3d/scene";
import { SkinPalette, create } from "../void3d/skinPalette";
import { SkinPose, SkinPoseError, bind, jointsMoved, syncSkinPose } from "../void3d/skinPose";

test "skin pose palette uses parent world and IBM, not another mesh model transform" {
	const scene = Scene3D.create(DrawContext.withUniformCapacity(0));
	const actor = addGroup(scene, scene.rootId(), {
		...Transform3D.identity(), position: { x: 10.0, y: 0.0, z: 0.0 },
	});
	const bone = addGroup(scene, actor, {
		...Transform3D.identity(), position: { x: 2.0, y: 0.0, z: 0.0 },
	});
	const palette = SkinPalette.create([0]);
	assert palette.ok;
	if (!palette.ok) { return; }
	const pose = SkinPose.bind(scene, [1], [actor, bone], [translation(-2.0, 0.0, 0.0)],
		[palette.value]);
	assert pose.ok;
	if (!pose.ok) { return; }
	assert !pose.value.ready;
	assert pose.value.syncSkinPose().ok;
	assert pose.value.ready;
	assert approx(scene.worlds[bone.index].m41, 12.0);
	assert approx(storedJoint(pose.value, 0, 3), 10.0);
	setLocal(scene, actor, { ...Transform3D.identity(), position: { x: 20.0, y: 0.0, z: 0.0 } });
	assert pose.value.syncSkinPose().ok;
	assert approx(storedJoint(pose.value, 0, 3), 20.0);
}

test "instances own palette outputs even when definitions and materials are shared" {
	const scene = Scene3D.create(DrawContext.withUniformCapacity(0));
	const a = addGroup(scene, scene.rootId(), Transform3D.identity());
	const b = addGroup(scene, scene.rootId(), {
		...Transform3D.identity(), position: { x: 5.0, y: 0.0, z: 0.0 },
	});
	const palette = SkinPalette.create([0]);
	assert palette.ok;
	if (!palette.ok) { return; }
	const first = SkinPose.bind(scene, [0], [a], [identity()], [palette.value]);
	const second = SkinPose.bind(scene, [0], [b], [identity()], [palette.value]);
	assert first.ok && second.ok;
	if (!first.ok || !second.ok) { return; }
	assert first.value.syncSkinPose().ok;
	assert second.value.syncSkinPose().ok;
	assert approx(storedJoint(first.value, 0, 3), 0.0);
	assert approx(storedJoint(second.value, 0, 3), 5.0);
	assert first.value.jointMatrices[0].m41 == 0 && second.value.jointMatrices[0].m41 == 5;
	setLocal(scene, a, { ...Transform3D.identity(), position: { x: 3.0, y: 0.0, z: 0.0 } });
	assert first.value.syncSkinPose().ok;
	assert first.value.jointMatrices[0].m41 == 3 && second.value.jointMatrices[0].m41 == 5;
}

test "a failed later palette publishes neither earlier palette nor pending joint worlds" {
	const scene = Scene3D.create(DrawContext.withUniformCapacity(0));
	const a = addGroup(scene, scene.rootId(), Transform3D.identity());
	const b = addGroup(scene, scene.rootId(), Transform3D.identity());
	const first = SkinPalette.create([0]);
	const second = SkinPalette.create([1]);
	assert first.ok && second.ok;
	if (!first.ok || !second.ok) { return; }
	let inverseBinds: Mat4[] = [identity(), identity()];
	const pose = SkinPose.bind(scene, [0, 1], [a, b], inverseBinds, [first.value, second.value]);
	assert pose.ok;
	if (!pose.ok) { return; }
	assert pose.value.syncSkinPose().ok;
	setLocal(scene, a, { ...Transform3D.identity(), position: { x: 7.0, y: 0.0, z: 0.0 } });
	const invalid: Mat4 = { ...identity(), m14: 1.0 };
	inverseBinds[1] = invalid;
	const failed = pose.value.syncSkinPose();
	assert !failed.ok;
	if (!failed.ok) { assert failed.error == SkinPoseError.Palette; }
	assert !pose.value.ready;
	assert storedJoint(pose.value, 0, 3) == 0.0 && pose.value.jointsMoved();
	assert pose.value.jointMatrices[0].m41 == 0;
	inverseBinds[1] = identity();
	assert pose.value.syncSkinPose().ok;
	assert pose.value.jointMatrices[0].m41 == 7 && storedJoint(pose.value, 0, 3) == 7;
}

test "stale joint ids invalidate the pose before a recycled node can be read" {
	const scene = Scene3D.create(DrawContext.withUniformCapacity(0));
	const bone = addGroup(scene, scene.rootId(), Transform3D.identity());
	const palette = SkinPalette.create([0]);
	assert palette.ok;
	if (!palette.ok) { return; }
	const pose = SkinPose.bind(scene, [0], [bone], [identity()], [palette.value]);
	assert pose.ok;
	if (!pose.ok) { return; }
	assert pose.value.syncSkinPose().ok;
	const _removed: int32 = remove(scene, bone);
	const _replacement = addGroup(scene, scene.rootId(), Transform3D.identity());
	const failed = pose.value.syncSkinPose();
	assert !failed.ok;
	if (!failed.ok) { assert failed.error == SkinPoseError.Target; }
	assert !pose.value.ready;
}

test "invalid joint cache shape fails without repairing or publishing it" {
	const scene = Scene3D.create(DrawContext.withUniformCapacity(0));
	const bone = addGroup(scene, scene.rootId(), Transform3D.identity());
	const palette = SkinPalette.create([0]);
	assert palette.ok;
	if (!palette.ok) { return; }
	const pose = SkinPose.bind(scene, [0], [bone], [identity()], [palette.value]);
	assert pose.ok;
	if (!pose.ok) { return; }
	assert pose.value.syncSkinPose().ok;
	const revision: uint64 = pose.value.revision;
	pose.value.jointMatrices.pop();
	const failed = pose.value.syncSkinPose();
	assert !failed.ok && failed.error == SkinPoseError.Shape;
	assert !pose.value.ready && pose.value.revision == revision;
	assert pose.value.jointMatrices.length == 0;
}

test "a pose is asked for again by a joint that moved, not by a clip that wrote it the same value" {
	const scene = Scene3D.create(DrawContext.withUniformCapacity(0));
	const actor = addGroup(scene, scene.rootId(), Transform3D.identity());
	const bone = addGroup(scene, actor, Transform3D.fromTranslation(vec3(1.0, 0.0, 0.0)));
	const other = addGroup(scene, scene.rootId(), Transform3D.identity());
	const palette = SkinPalette.create([0]);
	assert palette.ok;
	if (!palette.ok) { return; }
	const pose = SkinPose.bind(scene, [0], [bone], [identity()], [palette.value]);
	assert pose.ok;
	if (!pose.ok) { return; }
	assert pose.value.jointsMoved() && pose.value.syncSkinPose().ok && !pose.value.jointsMoved();
	setAnimatedLocal(scene, bone, Transform3D.fromTranslation(vec3(1.0, 0.0, 0.0)));
	setLocal(scene, other, Transform3D.fromTranslation(vec3(3.0, 0.0, 0.0)));
	assert syncWorld(scene) == 1 && !pose.value.jointsMoved();
	setLocal(scene, actor, Transform3D.fromTranslation(vec3(0.0, 5.0, 0.0)));
	assert syncWorld(scene) == 2 && pose.value.jointsMoved();
	assert pose.value.syncSkinPose().ok && !pose.value.jointsMoved();
	assert storedJoint(pose.value, 0, 7) == 5.0;
	detach(scene, bone);
	assert pose.value.jointsMoved();
	attach(scene, actor, bone);
	const _attached: int32 = syncWorld(scene);
	assert pose.value.jointsMoved() && pose.value.syncSkinPose().ok && !pose.value.jointsMoved();
}

test "a joint detached after a pose found it connected is refused, and posed again once attached" {
	const scene = Scene3D.create(DrawContext.withUniformCapacity(0));
	const bone = addGroup(scene, scene.rootId(), Transform3D.identity());
	const palette = SkinPalette.create([0]);
	assert palette.ok;
	if (!palette.ok) { return; }
	const pose = SkinPose.bind(scene, [0], [bone], [identity()], [palette.value]);
	assert pose.ok;
	if (!pose.ok) { return; }
	assert pose.value.syncSkinPose().ok;
	detach(scene, bone);
	const failed = pose.value.syncSkinPose();
	assert !failed.ok && failed.error == SkinPoseError.Target;
	attach(scene, scene.rootId(), bone);
	assert pose.value.syncSkinPose().ok;
}
