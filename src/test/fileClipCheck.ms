import {
	AnimationClock, AnimationEvents, CrossingKind, addEvent, advance, clipSeconds, empty, forClip, frameAt,
	isFinished, seconds,
} from "../void3d/animation";
import { GltfAnimation } from "../void3d/gltf";
import { GltfCurve, GltfCurveMode, GltfCurvePath, GltfWeightCurve, forValues, forWeightValues } from "../void3d/gltfCurve";
import { approx } from "./helpers";

function moved(node: int32, last: float32): GltfAnimation {
	const curve = GltfCurve.forValues(
		GltfCurvePath.Translation, GltfCurveMode.Linear, [0.0, last], [0.0, 0.0, 0.0, 1.0, 0.0, 0.0]);
	if (!curve.ok) { unreachable; }
	return {
		name: "moved", tracks: [{ sourceNode: node, curve: curve.value }], weightTracks: [], pointerTracks: [],
		leftOut: [],
	};
}

function clockOf(clip: GltfAnimation, loops: boolean): AnimationClock {
	const made = AnimationClock.forClip(clip, loops);
	if (made.ok) { return made.value; }
	unreachable;
}

// What `steps` steps of `dt` seconds report: `name@seconds`, "end@seconds" for the end.
function played(ref clock: AnimationClock, ref events: AnimationEvents, dt: float64, steps: int32): string[] {
	const said: string[] = [];
	for (let i = 0; i < steps; i++) {
		const crossed = advance(clock, events, dt);
		if (!crossed.ok) { unreachable; }
		for (const at of crossed.value) {
			const when: string = ((at.frame as float64) / clock.sampling).toFixed(2);
			said.push(`${at.kind == CrossingKind.End ? "end" : at.name}@${when}`);
		}
	}
	return said;
}

test "a file's clip is as long as the last key of its longest track, morph weights included" {
	let clip = moved(0, 0.5);
	assert approx(clip.clipSeconds() as float32, 0.5);
	const weights = GltfWeightCurve.forWeightValues(GltfCurveMode.Linear, 1, [0.0, 1.25], [0.0, 1.0]);
	if (!weights.ok) { unreachable; }
	clip.weightTracks.push({ sourceNode: 0, curve: weights.value });
	assert approx(clip.clipSeconds() as float32, 1.25);
}

test "a looping clip wraps at its own length, not at a whole sixtieth" {
	let clock = clockOf(moved(0, 1.01), true);
	let events = AnimationEvents.empty();
	assert addEvent(events, clock, clock.frameAt(0.35), "step").ok;
	assert played(clock, events, 0.101, 10).join(" ") == "step@0.35 end@1.01";
	assert approx(clock.seconds() as float32, 0.0) || approx(clock.seconds() as float32, 1.01);
	assert played(clock, events, 0.101, 100).filter((said) => said == "step@0.35").length == 10;
}

test "a clip played once reports its end once and stays on its last pose" {
	let clock = clockOf(moved(0, 0.4), false);
	let events = AnimationEvents.empty();
	assert addEvent(events, clock, clock.frameAt(0.4), "land").ok;
	assert played(clock, events, 0.25, 6).join(" ") == "land@0.40 end@0.40";
	assert clock.isFinished() && approx(clock.seconds() as float32, 0.4);
}

test "a clip of one key is one frame, and an event past a clip is refused" {
	const still = clockOf(moved(0, 0.5), true);
	let events = AnimationEvents.empty();
	assert !addEvent(events, still, still.frameAt(0.6), "late").ok;
	const curve = GltfCurve.forValues(GltfCurvePath.Translation, GltfCurveMode.Linear, [0.0], [1.0, 0.0, 0.0]);
	if (!curve.ok) { unreachable; }
	const posed = clockOf({
		name: "posed", tracks: [{ sourceNode: 0, curve: curve.value }], weightTracks: [], pointerTracks: [], leftOut: [],
	}, false);
	assert posed.frameCount == 1 && posed.seconds() == 0.0;
}
