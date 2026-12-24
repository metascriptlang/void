import { MeshId, NO_MESH } from "../../void3d/draw";
import { eulerQuat } from "../../math/math3d";
import { Transform3D, NO_NODE_ID } from "../../void3d/scene";
import {
	AnimationClock,
	AnimationError,
	Interpolation,
	ObjectAnimation,
	MeshFrameAnimation,
	update,
	addTrack,
	bindTracks,
	syncPose,
	bindMeshFrames,
	syncMeshFrame,
} from "../../void3d/animation";
import { CampfireError, stepFailed, context, tree } from "./stage";
import { FLICKER_FRAMES } from "./lights";

const SPIN_KEYS: int32 = 32;

let logSpinPerFrame: float32 = 0.0;

let flameFrames: MeshFrameAnimation = {
	context: context,
	clock: {
		frameCount: 0,
		sampling: 0.0,
		speed: 0.0,
		frame: 0.0,
		loop: false,
		pause: true,
		interpolation: Interpolation.Step,
	},
	name: "",
	target: NO_NODE_ID,
	meshes: [],
	bound: false,
	shown: NO_MESH,
	closed: false,
};

let logSpin: ObjectAnimation = ObjectAnimation.forClock(flameFrames.clock);
let stoneFrames: MeshFrameAnimation = flameFrames;

// For the seventh capture configuration: turn the log group a little every frame, as a stepped
// keyframe animation of SPIN_KEYS keys that then holds its last one. It is the one thing the
// standing campfire does not exercise — a node that moves after setup, and a child whose world
// matrix is its parent's times its own. Zero leaves the group at the identity.
export function configureCampfireLogSpin(radiansPerFrame: float32): void {
	logSpinPerFrame = radiansPerFrame;
}

function flickerFrames(
	name: string,
	meshes: Readonly<Span<MeshId>>,
): Result<MeshFrameAnimation, AnimationError> {
	const perFlicker: float64 = 1.0 / (FLICKER_FRAMES as float64);
	const count = meshes.length as int32;
	const clock = try AnimationClock.forFrames(count, perFlicker, Interpolation.Step);
	const frames = try MeshFrameAnimation.forMeshes(context, clock, name, meshes);
	const _bound = try bindMeshFrames(frames, tree, tree.rootId());
	return Result.ok(frames);
}

function spinLogs(): Result<void, AnimationError> {
	let clock = try AnimationClock.forFrames(SPIN_KEYS, 1.0, Interpolation.Step);
	clock.loop = false;
	logSpin = ObjectAnimation.forClock(clock);
	let turns: Vec<Transform3D> = [];
	for (let i = 0; i < SPIN_KEYS; i++) {
		const angle: float32 = logSpinPerFrame * (i as float32);
		turns.push({ ...Transform3D.identity(), rotation: eulerQuat(0.0, angle, 0.0) });
	}
	const _track = try addTrack(logSpin, "logs", turns);
	const _bound = try bindTracks(logSpin, tree, tree.rootId());
	return Result.ok(null);
}

// The example's clock runs in frames, not seconds: every animation is updated by 1.0 per
// frame, so a sampling rate is keys per frame. The flame steps one atlas cell every
// FLICKER_FRAMES frames; the log spin is one key per frame.
export function setupAnimations(
	flameMeshes: Readonly<Span<MeshId>>,
	stoneMeshes: Readonly<Span<MeshId>>,
): Result<void, AnimationError> {
	flameFrames = try flickerFrames("flame", flameMeshes);
	stoneFrames = try flickerFrames("bakedStone", stoneMeshes);
	if (logSpinPerFrame != 0.0) { try spinLogs(); }
	return Result.ok(null);
}

export function poseAnimations(): Result<void, CampfireError> {
	if (logSpinPerFrame != 0.0) {
		const spun = syncPose(logSpin, tree);
		if (!spun.ok) {
			const why = spun.error.toString();
			return Result.err(stepFailed(`the log spin could not pose the logs, ${why}`));
		}
	}
	const flamed = syncMeshFrame(flameFrames, tree);
	if (!flamed.ok) {
		const why = flamed.error.toString();
		return Result.err(stepFailed(`the flame could not swap its frame, ${why}`));
	}
	const swapped = syncMeshFrame(stoneFrames, tree);
	if (!swapped.ok) {
		const why = swapped.error.toString();
		return Result.err(stepFailed(`the stone frame swap was refused, ${why}`));
	}
	return Result.ok(null);
}

function advanced(ref clock: AnimationClock, name: string): boolean {
	const moved = update(clock, 1.0);
	if (!moved.ok) {
		console.log(`campfire: the ${name} clock was refused, ${moved.error.toString()}`);
	}
	return moved.ok;
}

export function advanceAnimations(): boolean {
	const flamed = advanced(flameFrames.clock, "flame");
	const swapped = advanced(stoneFrames.clock, "stone");
	const spun = advanced(logSpin.clock, "spin");
	return flamed && swapped && spun;
}
