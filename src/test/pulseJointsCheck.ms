import {
	POSE_TOLERANCE, compareRuns, syntheticClip, syntheticSkeleton,
} from "../../tests/bench/pulseJointsRig";

const JOINTS: int32 = 4;
const FRAMES: int32 = 12;
const DT: float64 = 1.0 / 50.0;
const TICKS: int32 = 150;

test "Pulse and syncPose pose the same joints within the crossfade tolerance over several loops" {
	const worst = compareRuns(syntheticSkeleton(JOINTS), syntheticClip(JOINTS, FRAMES), DT, TICKS, 0);
	assert worst < POSE_TOLERANCE, worst.toString();
}

test "a Pulse player one frame ahead of syncPose is outside the tolerance" {
	const worst = compareRuns(syntheticSkeleton(JOINTS), syntheticClip(JOINTS, FRAMES), DT, TICKS, 1);
	assert worst > POSE_TOLERANCE, worst.toString();
}
