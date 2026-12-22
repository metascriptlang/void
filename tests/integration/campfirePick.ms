// Taps through the view and blit the campfire was drawn with: a snapping, panning camera with a
// margin, so the blit carries a remainder, and the logs turning. Each tap is aimed with `project`
// through that same pair, so a mapping error both share passes; nothing reads pixels.
import {
	CampfireTargets,
	PixelOfError,
	campfirePixelOf,
	campfireTap,
	campfireTargets,
	configureCampfire,
	configureCampfireCamera,
	configureCampfireLogSpin,
	frameCampfire,
	initCampfire,
} from "../../src/examples/campfireScene";
import { Vec3 } from "../../src/math/math3d";
import { PickError, PickHit } from "../../src/void3d/pick";
import { PixelArtSettings } from "../../src/void3d/pixelArtRenderer";
import { NodeId3D } from "../../src/void3d/scene";
import { voidCaptureExit } from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

const TAP_FRAME: int32 = 12;
let frames: int32 = 0;
let failures: int32 = 0;

function verdict(name: string, right: boolean, what: string): void {
	if (!right) { failures = failures + 1; }
	console.log(`${right ? "PASS" : "FAIL"} campfire pick: ${name}: ${what}`);
}

function tap(name: string, on: NodeId3D, owner: NodeId3D | null): void {
	const aimed: Result<Vec3, PixelOfError> = campfirePixelOf(on);
	if (!aimed.ok) {
		verdict(name, false, `the target is not a live mesh node, ${aimed.error.toString()}`);
		return;
	}
	const x: float32 = (Math.floor(aimed.value.x) as float32) + 0.5;
	const y: float32 = (Math.floor(aimed.value.y) as float32) + 0.5;
	const picked: Result<PickHit, PickError> = campfireTap(x, y);
	if (!picked.ok) {
		verdict(name, owner === null, `pixel=(${x}, ${y}) nothing hit`);
		return;
	}
	const hit: PickHit = picked.value;
	const right: boolean = owner !== null && hit.owner.index == owner.index &&
		hit.owner.generation == owner.generation;
	verdict(name, right, `pixel=(${x}, ${y}) owner=${hit.owner.index} mesh=${hit.mesh.index} ` +
		`distance=${hit.distance}`);
}

function frame(): void {
	frameCampfire();
	frames = frames + 1;
	if (frames < TAP_FRAME) { return; }
	const targets: CampfireTargets = campfireTargets();
	tap("logs", targets.firstLog, targets.logs);
	tap("bakedStone", targets.bakedStone, targets.bakedStone);
	tap("plainStone", targets.plainStone, null);
	voidCaptureExit(failures == 0 ? 0 : 1);
}

configureCampfire({ ...PixelArtSettings.full(), margin: 1 }, false);
configureCampfireCamera(true, 0.3);
configureCampfireLogSpin(0.11);
voidRunConfigured(1280, 720, 1, 0, initCampfire, frame);
