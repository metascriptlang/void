// A 2D node cut by what stands nearer in the screen's depth buffer (setDepth): a wall over the left half
// at depth 0.5, then a red band for each way a node draws. VOID_NODE_DEPTH_UNASKED=1 leaves the screen
// without a depth buffer, which a node with a depth refuses.
import { gfxSetup, setScreenDepth } from "../../src/host/gpu";
import { endPass, commit } from "../../src/gpu/door";
import {
	NodeRef, Scene2D, addChild, at, clearChanges, graphics, scrollTo, setDepth, setFilter, setTransform3d,
	sprite,
} from "../../src/void2d/node";
import { add, beginScreen, create, drawScreen, prepare } from "../../src/void2d/scene";
import { fillEllipse } from "../../src/void2d/graphics";
import { setup2d } from "../../src/void2d/draw";
import { Color, blurFilter, rgba, whiteTile } from "../../src/void2d/types";
import {
	voidCaptureBackend, voidCaptureGrab, voidCapturePixel, voidCaptureEnvInt, voidCaptureExit,
} from "../capture/capture.h";
import { voidRunConfigured } from "../harness/window";

const WIDTH: int32 = 200;
const HEIGHT: int32 = 240;
const BAND: float32 = 20.0;
const RED: Color = rgba(1.0, 0.0, 0.0, 1.0);
// A CSS matrix3d, column-major, whose perspective shrinks what lies to the right.
const TILT: float64[] = [1.0, 0.0, 0.0, 0.0004, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0];

struct Band {
	name: string;
	node: NodeRef;
	overWall: boolean;
	overGround: boolean;
}

const s: Scene2D = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
let bands: Vec<Band> = [];
let frames: int32 = 0;

function strip(): NodeRef { return s.rect(180.0, 14.0, RED); }

function band(name: string, node: NodeRef, overWall: boolean, overGround: boolean): void {
	const y: float32 = 3.0 + BAND * (bands.length as float32);
	s.add(node.at(10.0, y));
	bands.push({ name, node, overWall, overGround });
}

function build(): void {
	s.add(s.rect(100.0, HEIGHT as float32, rgba(0.0, 0.0, 1.0, 1.0)).setDepth(0.5));
	band("a box behind the wall", strip().setDepth(0.75), false, true);
	band("a box before the wall", strip().setDepth(0.25), true, true);
	band("a box as deep as the wall", strip().setDepth(0.5), true, true);
	band("a box with no depth", strip(), true, true);
	const child = s.group().setDepth(0.75);
	child.addChild(strip());
	band("a child of a node behind the wall", child, false, true);
	const nearer = s.group().setDepth(0.75);
	nearer.addChild(strip().setDepth(0.25));
	band("a child nearer than its parent", nearer, true, true);
	const mesh = s.graphics().setDepth(0.75);
	mesh.fillEllipse(90.0, 7.0, 90.0, 7.0, RED);
	band("a mesh behind the wall", mesh, false, true);
	const image = s.sprite(whiteTile(180.0, 14.0)).setColor(RED).setDepth(0.75);
	band("a sprite behind the wall", image, false, true);
	const blurred = strip().setDepth(0.75);
	blurred.setFilter(blurFilter(1.0));
	band("a filtered box behind the wall", blurred, false, true);
	const list = s.mask(180.0, 14.0).setDepth(0.75);
	list.addChild(strip().at(0.0, 5.0));
	list.scrollTo(0.0, 5.0);
	band("a scrolled box behind the wall", list, false, true);
	const tilted = strip().setDepth(0.75);
	tilted.setTransform3d(TILT);
	band("a tilted box behind the wall", tilted, false, true);
	band("a box past the far end", strip().setDepth(1.5), false, false);
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	if (voidCaptureEnvInt("VOID_NODE_DEPTH_UNASKED", 0) == 0) { setScreenDepth(true); }
	gfxSetup();
	setup2d();
	build();
}

function fail(message: string): void {
	console.log(`FAIL node depth: frame ${frames}: ${message}`);
	voidCaptureExit(1);
}

function red(x: int32, y: int32): boolean {
	const rgb: int64 = voidCapturePixel(0, x, y) >> 8;
	return ((rgb >> 16) & 0xFF) > 200 && ((rgb >> 8) & 0xFF) < 40 && (rgb & 0xFF) < 40;
}

function check(): void {
	for (let k: int32 = 0; k < (bands.length as int32); k++) {
		const b: Band = bands[k];
		const y: int32 = (BAND as int32) * k + 10;
		if (red(60, y) != b.overWall) { fail(`${b.name} ${b.overWall ? "is cut" : "shows"} over the wall`); }
		if (red(140, y) != b.overGround) { fail(`${b.name} ${b.overGround ? "is missing" : "shows"} beside it`); }
	}
}

// The first and the last band change places, which moves two depths and records nothing again.
function swap(): void {
	const last: int32 = (bands.length as int32) - 1;
	bands[0].node.setDepth(1.5);
	bands[0].overGround = false;
	bands[last].node.setDepth(0.25);
	bands[last].overWall = true;
	bands[last].overGround = true;
}

function frame(): void {
	const patches: int32 = s.patches;
	s.prepare(WIDTH as float32, HEIGHT as float32, 1.0);
	s.beginScreen();
	s.drawScreen();
	endPass();
	commit();
	if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
	check();
	frames = frames + 1;
	if (frames == 1) { swap(); return; }
	if (s.patches != patches + 1 || s.repainted != 0) { fail("a depth that moved recorded the scene again"); }
	console.log("PASS node depth: each way a node draws is cut by the wall it stands behind");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
