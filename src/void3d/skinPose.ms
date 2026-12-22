import { Mat4, identity, multiplyAffine } from "../math/math3d";
import { Scene3D, NodeId3D, isLive, syncWorld, worldOf } from "./scene";
import { SkinPalette, SKIN_PALETTE_FLOATS, create, paletteBlock, writePalette } from "./skinPalette";
import { allocateJoints, freeJoints, writeJoints } from "./skinJoints";

export enum SkinPoseError {
	Shape,
	Target,
	Palette,
}

export interface SkinPose {
	readonly scene: Scene3D;
	joints: Vec<NodeId3D>;
	inverseBindMatrices: Vec<Mat4>;
	palettes: Vec<SkinPalette>;
	jointBases: Vec<int32>;
	users: int32;
	worlds: Vec<Mat4>;
	pendingWorlds: Vec<Mat4>;
	jointMatrices: Vec<Mat4>;
	pendingJointMatrices: Vec<Mat4>;
	blocks: Vec<Vec<float32>>;
	pendingBlocks: Vec<Vec<float32>>;
	ready: boolean;
	revision: uint64;
}

export function bind(
	this typeof SkinPose,
	scene: Scene3D,
	sourceJoints: Readonly<Span<int32>>,
	mappedNodes: Readonly<Span<NodeId3D>>,
	inverseBindMatrices: Readonly<Span<Mat4>>,
	palettes: Readonly<Span<SkinPalette>>,
): Result<SkinPose, SkinPoseError> {
	if (sourceJoints.length < 1 || sourceJoints.length > 0x7fffffff ||
		inverseBindMatrices.length != sourceJoints.length || palettes.length < 1) {
		return Result.err(SkinPoseError.Shape);
	}
	let pose: SkinPose = {
		scene: scene, joints: [], inverseBindMatrices: [], palettes: [], jointBases: [], users: 0,
		worlds: [], pendingWorlds: [], jointMatrices: [], pendingJointMatrices: [],
		blocks: [], pendingBlocks: [], ready: false, revision: 0,
	};
	for (const source of sourceJoints) {
		if (source < 0 || source >= mappedNodes.length || !isLive(scene, mappedNodes[source])) {
			return Result.err(SkinPoseError.Target);
		}
		pose.joints.push(mappedNodes[source]);
		pose.worlds.push(identity());
		pose.pendingWorlds.push(identity());
		pose.jointMatrices.push(identity());
		pose.pendingJointMatrices.push(identity());
	}
	for (const matrix of inverseBindMatrices) { pose.inverseBindMatrices.push({ ...matrix }); }
	for (const palette of palettes) {
		const made = SkinPalette.create(palette.joints);
		if (!made.ok) { return Result.err(SkinPoseError.Palette); }
		for (const joint of made.value.joints) {
			if (joint >= sourceJoints.length) { return Result.err(SkinPoseError.Palette); }
		}
		pose.palettes.push(made.value);
		pose.blocks.push(paletteBlock());
		pose.pendingBlocks.push(paletteBlock());
	}
	for (const palette of pose.palettes) {
		pose.jointBases.push(allocateJoints(scene.context.joints, palette.joints.length as int32));
	}
	return Result.ok(pose);
}

// A mesh node starts drawing with the pose; a pose whose runs were given back takes new ones.
export function attachSkin(this pose: SkinPose): void {
	if (pose.users == 0 && pose.jointBases[0] < 0) {
		for (let part = 0; part < pose.palettes.length; part++) {
			pose.jointBases[part] =
				allocateJoints(pose.scene.context.joints, pose.palettes[part].joints.length as int32);
			writeJoints(pose.scene.context.joints, pose.jointBases[part],
				pose.palettes[part].joints.length as int32, pose.blocks[part]);
		}
	}
	pose.users += 1;
}

// A mesh node stops drawing with the pose; the last one gives the pose's runs back.
export function detachSkin(this pose: SkinPose): void {
	if (pose.users < 1) {
		console.log("void3d: detachSkin on a pose no node draws with");
		unreachable;
	}
	pose.users -= 1;
	if (pose.users > 0) { return; }
	for (let part = 0; part < pose.palettes.length; part++) {
		freeJoints(pose.scene.context.joints, pose.jointBases[part],
			pose.palettes[part].joints.length as int32);
		pose.jointBases[part] = -1;
	}
}

function sameWorld(a: Mat4, b: Mat4): boolean {
	return a.m11 == b.m11 && a.m12 == b.m12 && a.m13 == b.m13 && a.m14 == b.m14 &&
		a.m21 == b.m21 && a.m22 == b.m22 && a.m23 == b.m23 && a.m24 == b.m24 &&
		a.m31 == b.m31 && a.m32 == b.m32 && a.m33 == b.m33 && a.m34 == b.m34 &&
		a.m41 == b.m41 && a.m42 == b.m42 && a.m43 == b.m43 && a.m44 == b.m44;
}

// Reads joint worlds as they stand, so the caller runs `syncWorld` first. A dead joint counts as
// moved so that the sync after it reports the error.
export function jointsMoved(this pose: SkinPose): boolean {
	if (!pose.ready || pose.worlds.length != pose.joints.length) { return true; }
	for (let i = 0; i < pose.joints.length; i++) {
		if (!isLive(pose.scene, pose.joints[i])) { return true; }
		if (!sameWorld(pose.scene.worlds[pose.joints[i].index], pose.worlds[i])) {
			return true;
		}
	}
	return false;
}

export function syncSkinPose(this pose: SkinPose): Result<int32, SkinPoseError> {
	pose.ready = false;
	if (pose.revision == (0xffffffffffffffff as uint64)) { return Result.err(SkinPoseError.Shape); }
	const count: int32 = pose.joints.length as int32;
	if (count < 1 || pose.inverseBindMatrices.length != count || pose.worlds.length != count ||
		pose.pendingWorlds.length != count || pose.jointMatrices.length != count ||
		pose.pendingJointMatrices.length != count || pose.palettes.length != pose.blocks.length ||
		pose.blocks.length != pose.pendingBlocks.length) {
		return Result.err(SkinPoseError.Shape);
	}
	for (const joint of pose.joints) {
		if (!isLive(pose.scene, joint) || !worldOf(pose.scene, joint).ok) {
			return Result.err(SkinPoseError.Target);
		}
	}
	const _synced: int32 = syncWorld(pose.scene);
	for (let i = 0; i < count; i++) {
		pose.pendingWorlds[i] = pose.scene.worlds[pose.joints[i].index];
	}
	for (let joint = 0; joint < count; joint++) {
		pose.pendingJointMatrices[joint] = pose.inverseBindMatrices[joint].multiplyAffine(
			pose.pendingWorlds[joint],
		);
	}
	for (let part = 0; part < pose.palettes.length; part++) {
		if (pose.blocks[part].length != SKIN_PALETTE_FLOATS ||
			pose.pendingBlocks[part].length != SKIN_PALETTE_FLOATS) {
			return Result.err(SkinPoseError.Shape);
		}
		const written = pose.palettes[part].writePalette(
			pose.pendingWorlds, pose.inverseBindMatrices, pose.pendingJointMatrices,
			pose.pendingBlocks[part],
		);
		if (!written.ok) { return Result.err(SkinPoseError.Palette); }
	}
	for (let part = 0; part < pose.palettes.length; part++) {
		if (pose.jointBases[part] < 0) { continue; }
		writeJoints(pose.scene.context.joints, pose.jointBases[part],
			pose.palettes[part].joints.length as int32, pose.pendingBlocks[part]);
	}
	const oldMatrices = move pose.jointMatrices;
	pose.jointMatrices = move pose.pendingJointMatrices;
	pose.pendingJointMatrices = move oldMatrices;
	const oldWorlds = move pose.worlds;
	pose.worlds = move pose.pendingWorlds;
	pose.pendingWorlds = move oldWorlds;
	const oldBlocks = move pose.blocks;
	pose.blocks = move pose.pendingBlocks;
	pose.pendingBlocks = move oldBlocks;
	pose.revision += 1;
	pose.ready = true;
	return Result.ok(pose.palettes.length as int32);
}
