import { Vec3, vec3 } from "../math/math3d";
import { MeshData, Rgba, addBox } from "../void3d/meshData";
import { Material, Phase } from "../void3d/material";
import { RenderState, Face } from "../gpu/state";
import { Program } from "../void3d/gpu3d";
import {
	Scene3D,
	NodeId3D,
	Transform3D,
	addMeshNode,
	addGroup,
	setLocal,
	setVisible,
	remove,
} from "../void3d/scene";
import { Camera3D, ProjectionKind } from "../void3d/camera";
import { MouseButton, MouseCursor } from "../platform/appEvent";
import {
	Interactives,
	InteractiveSettings,
	InteractiveEvent,
	InteractiveEventKind,
	HitShape,
	PointerAction,
	PointerCamera,
	PointerInput,
	KeyAction,
	KeyInput,
	ANY_POINTER,
	setInteractive,
	removeInteractive,
	dispatchPointers,
	dispatchKeys,
	cursorOf,
	isOver,
	focus,
	blur,
	hasFocus,
	startCapture,
	stopCapture,
	isCapturing,
} from "../void3d/interactive";
import { contextOf, writeTables } from "./drawHelpers";
import { DrawContext } from "../void3d/draw";
import { Ray } from "../void3d/ray";
import { Sphere3D, rayIntersection } from "../void3d/sphere";

const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };

struct Fixture {
	context: DrawContext;
	scene: Scene3D;
	camera: PointerCamera;
	interactives: Interactives;
	a: NodeId3D;
	b: NodeId3D;
	f: NodeId3D;
	k: NodeId3D;
}

function unitBox(): MeshData {
	let data: MeshData = MeshData.empty();
	const _box: int32 = try addBox(data, {
		base: vec3(0.0, 0.0, 0.0),
		size: vec3(1.0, 1.0, 1.0),
		yaw: 0.0,
		tilt: 0.0,
		color: WHITE,
	}) catch -1;
	return data;
}

function boxAt(scene: Scene3D, context: DrawContext, at: Vec3): NodeId3D {
	const added = addMeshNode(scene, scene.rootId(), Transform3D.fromTranslation(at),
		context.meshAt(0), context.materialAt(0));
	if (!added.ok) { unreachable; }
	return added.value;
}

function fixture(): Fixture {
	const context: DrawContext = contextOf(1, 1);
	const state: RenderState = RenderState.defaults().withCulling(Face.None);
	writeTables(context, [unitBox()], [Material.plain(Program.Lit, state, Phase.Opaque)]);
	const scene: Scene3D = Scene3D.create(context);
	const request: Camera3D = {
		position: vec3(0.0, 0.5, 5.0), yaw: 0.0, pitch: 0.0,
		nearPlane: -20.0, farPlane: 20.0,
		projection: { kind: ProjectionKind.Orthographic, worldPerTexel: 0.02, snap: false },
	};
	const resolved = request.resolve(320, 240);
	if (!resolved.ok) { unreachable; }
	const camera: PointerCamera = {
		view: resolved.value,
		blit: { width: 320, height: 240, scale: 2, offsetX: 0.0, offsetY: 0.0 },
		width: 640.0,
		height: 480.0,
	};
	const interactives = Interactives.create();
	const made: Fixture = {
		context: context,
		scene: scene,
		camera: camera,
		interactives: interactives,
		a: boxAt(scene, context, vec3(-2.0, 0.0, 0.0)),
		b: boxAt(scene, context, vec3(2.0, 0.0, 0.0)),
		f: boxAt(scene, context, vec3(0.0, 0.0, 1.5)),
		k: boxAt(scene, context, vec3(0.0, 0.0, -1.5)),
	};
	for (const node of [made.a, made.b, made.f, made.k]) {
		setInteractive(interactives, scene, node, InteractiveSettings.defaults());
	}
	return made;
}

function pixelOf(fixture: Fixture, x: float32): Vec3 {
	const camera = fixture.camera;
	return camera.view.project(vec3(x, 0.5, 0.0), camera.blit);
}

function input(
	fixture: Fixture, pointer: int32, action: PointerAction, x: float32, button: MouseButton,
): PointerInput {
	const pixel: Vec3 = pixelOf(fixture, x);
	return {
		pointer: pointer,
		action: action,
		x: pixel.x,
		y: pixel.y,
		button: button,
		wheelDelta: action == PointerAction.Wheel ? 2.5 : 0.0,
	};
}

function at(fixture: Fixture, action: PointerAction, x: float32): PointerInput {
	return input(fixture, 0, action, x, MouseButton.Left);
}

function right(fixture: Fixture, action: PointerAction): PointerInput {
	return input(fixture, 0, action, -2.0, MouseButton.Right);
}

function second(fixture: Fixture, action: PointerAction, x: float32): PointerInput {
	return input(fixture, 1, action, x, MouseButton.Left);
}

function nameOf(fixture: Fixture, node: NodeId3D): string {
	if (node.index == fixture.a.index) { return "A"; }
	if (node.index == fixture.b.index) { return "B"; }
	if (node.index == fixture.f.index) { return "F"; }
	if (node.index == fixture.k.index) { return "K"; }
	return "?";
}

function told(fixture: Fixture, events: Readonly<Span<InteractiveEvent>>, checks: boolean): string {
	let words: string = "";
	for (const event of events) {
		if (event.kind == InteractiveEventKind.Check && !checks) { continue; }
		const star: string = event.outside ? "*" : "";
		const who: string = event.pointer <= 0 ? "" : `@${event.pointer}`;
		const word: string = `${event.kind.toString()}${star}:${nameOf(fixture, event.target)}${who}`;
		words = words.length == 0 ? word : `${words} ${word}`;
	}
	return words;
}

function run(fixture: Fixture, inputs: Readonly<Span<PointerInput>>): string {
	const events = dispatchPointers(fixture.interactives, fixture.scene, fixture.camera, inputs);
	if (!events.ok) { return "error"; }
	return told(fixture, events.value, false);
}

test "moving onto, across and off pickable nodes sends Move, then Out, then Over" {
	const fx = fixture();
	assert run(fx, [at(fx, PointerAction.Move, -2.0)]) == "Move:A Over:A";
	assert isOver(fx.interactives, 0, fx.a);
	assert cursorOf(fx.interactives, 0) == MouseCursor.PointingHand;
	assert run(fx, [at(fx, PointerAction.Move, -2.1)]) == "Move:A";
	assert run(fx, [at(fx, PointerAction.Move, 2.0)]) == "Move:B Out:A Over:B";
	assert run(fx, [at(fx, PointerAction.Move, 4.0)]) == "Out:B";
	assert cursorOf(fx.interactives, 0) == MouseCursor.Default;
	assert !isOver(fx.interactives, 0, fx.b);
}

test "leaving the window sends Out, and a still pointer over a moving node is checked" {
	const fx = fixture();
	assert run(fx, [at(fx, PointerAction.Move, 2.0)]) == "Move:B Over:B";
	const still = dispatchPointers(fx.interactives, fx.scene, fx.camera, []);
	assert still.ok;
	if (!still.ok) { return; }
	assert told(fx, still.value, true) == "Check:B";
	setLocal(fx.scene, fx.b, Transform3D.fromTranslation(vec3(6.0, 0.0, 0.0)));
	setLocal(fx.scene, fx.a, Transform3D.fromTranslation(vec3(2.0, 0.0, 0.0)));
	const swapped = dispatchPointers(fx.interactives, fx.scene, fx.camera, []);
	assert swapped.ok;
	if (!swapped.ok) { return; }
	assert told(fx, swapped.value, true) == "Check:A Out:B Over:A";
	assert run(fx, [at(fx, PointerAction.Leave, 2.0)]) == "Out:A";
	const away = dispatchPointers(fx.interactives, fx.scene, fx.camera, []);
	assert away.ok && away.value.length == 0;
}

test "push and release on one node clicks it; a release elsewhere does not" {
	const fx = fixture();
	assert run(fx, [
		at(fx, PointerAction.Push, -2.0),
		at(fx, PointerAction.Release, -2.0),
	]) == "Push:A Release:A Click:A Over:A";
	assert run(fx, [
		at(fx, PointerAction.Push, -2.0),
		at(fx, PointerAction.Move, 2.0),
		at(fx, PointerAction.Release, 2.0),
	]) == "Push:A Move:B Out:A Over:B Release:B Release*:A ReleaseOutside:A";
	assert run(fx, [
		at(fx, PointerAction.Push, -2.0),
		at(fx, PointerAction.Release, 4.0),
	]) == "Push:A Release*:A ReleaseOutside:A Out:B";
}

test "a right button is ignored unless the node enables it" {
	const fx = fixture();
	assert run(fx, [right(fx, PointerAction.Push), right(fx, PointerAction.Release)]) ==
		"Over:A";
	setInteractive(fx.interactives, fx.scene, fx.a,
		{ ...InteractiveSettings.defaults(), enableRightButton: true });
	assert run(fx, [right(fx, PointerAction.Push), right(fx, PointerAction.Release)]) ==
		"Push:A Release:A Click:A";
}

test "a front node blocks the one behind unless it propagates, cancels or ranks lower" {
	const fx = fixture();
	assert run(fx, [at(fx, PointerAction.Move, 0.0)]) == "Move:F Over:F";
	assert run(fx, [at(fx, PointerAction.Push, 0.0)]) == "Push:F";
	assert run(fx, [at(fx, PointerAction.Release, 0.0)]) == "Release:F Click:F";
	setInteractive(fx.interactives, fx.scene, fx.f,
		{ ...InteractiveSettings.defaults(), propagateEvents: true });
	assert run(fx, [at(fx, PointerAction.Move, 0.01)]) == "Move:F Move:K Over:K";
	assert isOver(fx.interactives, 0, fx.f) && isOver(fx.interactives, 0, fx.k);
	setInteractive(fx.interactives, fx.scene, fx.f,
		{ ...InteractiveSettings.defaults(), cancelEvents: true });
	assert run(fx, [at(fx, PointerAction.Move, 0.0)]) == "Move:F Move:K Out:F";
	assert run(fx, [at(fx, PointerAction.Push, 0.0)]) == "Push:F Push:K";
	setInteractive(fx.interactives, fx.scene, fx.f, InteractiveSettings.defaults());
	setInteractive(fx.interactives, fx.scene, fx.k,
		{ ...InteractiveSettings.defaults(), priority: 1 });
	assert run(fx, [at(fx, PointerAction.Release, 0.0)]) == "Release:K Click:K";
}

function ball(radius: float32): HitShape {
	const sphere: Sphere3D = { center: vec3(0.0, 0.0, 0.0), radius: radius };
	return (ray: Ray): float32 => {
		const met = sphere.rayIntersection(ray);
		return met.ok ? met.value : -1.0;
	};
}

function shaped(shape: HitShape, precise: HitShape | null = null): InteractiveSettings {
	return { ...InteractiveSettings.defaults(), shape: shape, preciseShape: precise };
}

test "a node with a shape is hit by it, with no mesh, and where the node's own scale puts it" {
	const fx = fixture();
	const place: Transform3D = Transform3D.fromTranslation(vec3(-1.0, 0.5, 0.0));
	const node = addGroup(fx.scene, fx.scene.rootId(), place);
	setInteractive(fx.interactives, fx.scene, node, shaped(ball(0.2)));
	assert run(fx, [at(fx, PointerAction.Move, -0.9)]) == "Move:? Over:?";
	assert isOver(fx.interactives, 0, node);
	assert run(fx, [at(fx, PointerAction.Move, -0.7)]) == "Out:?";
	setLocal(fx.scene, node, { ...place, scale: vec3(2.0, 2.0, 2.0) });
	assert run(fx, [at(fx, PointerAction.Move, -0.7)]) == "Move:? Over:?";
	const push = at(fx, PointerAction.Push, -1.0);
	const events = dispatchPointers(fx.interactives, fx.scene, fx.camera, [push]);
	assert events.ok && (events.value[0].point - vec3(-1.0, 0.5, 0.4)).length() < 0.03;
	setVisible(fx.scene, node, false);
	assert run(fx, [at(fx, PointerAction.Move, -0.7)]) == "Out:?";
}

test "a shape stands in place of the node's meshes, past them and through them" {
	const fx = fixture();
	setInteractive(fx.interactives, fx.scene, fx.a, shaped(ball(0.9)));
	assert run(fx, [at(fx, PointerAction.Move, -2.7)]) == "Move:A Over:A";
	setInteractive(fx.interactives, fx.scene, fx.f, shaped((_ray: Ray): float32 => -1.0));
	assert run(fx, [at(fx, PointerAction.Move, 0.0)]) == "Move:K Out:A Over:K";
}

test "of two shapes met, the one whose precise shape is missed comes last" {
	const fx = fixture();
	setInteractive(fx.interactives, fx.scene, fx.f, shaped(ball(0.9)));
	setInteractive(fx.interactives, fx.scene, fx.k, shaped(ball(0.9)));
	assert run(fx, [at(fx, PointerAction.Move, 0.0)]) == "Move:F Over:F";
	setInteractive(fx.interactives, fx.scene, fx.f, shaped(ball(0.9), ball(0.1)));
	assert run(fx, [at(fx, PointerAction.Move, 0.0)]) == "Move:K Out:F Over:K";
}

test "the wheel goes to the node under the pointer and nowhere when nothing is hit" {
	const fx = fixture();
	const wheel = dispatchPointers(fx.interactives, fx.scene, fx.camera,
		[at(fx, PointerAction.Wheel, 2.0)]);
	assert wheel.ok;
	if (!wheel.ok) { return; }
	assert told(fx, wheel.value, false) == "Wheel:B";
	assert wheel.value[0].wheelDelta == 2.5;
	assert Math.abs(wheel.value[0].point.x - 2.0) < 0.05;
	assert run(fx, [at(fx, PointerAction.Wheel, 4.0)]) == "";
}

test "two pointers keep their own hover and press" {
	const fx = fixture();
	assert run(fx, [at(fx, PointerAction.Move, -2.0), second(fx, PointerAction.Move, 2.0)]) ==
		"Move:A Over:A Move:B@1 Over:B@1";
	assert isOver(fx.interactives, 0, fx.a) && !isOver(fx.interactives, 1, fx.a);
	assert run(fx, [at(fx, PointerAction.Push, -2.0), second(fx, PointerAction.Release, -2.0)]) ==
		"Push:A Release:A@1 Out:B@1 Over:A@1";
	assert run(fx, [at(fx, PointerAction.Release, -2.0)]) == "Release:A Click:A";
}

test "a removed or freed interactive leaves the lists without an Out" {
	const fx = fixture();
	assert run(fx, [at(fx, PointerAction.Move, -2.0)]) == "Move:A Over:A";
	removeInteractive(fx.interactives, fx.scene, fx.a);
	assert !isOver(fx.interactives, 0, fx.a);
	assert run(fx, [at(fx, PointerAction.Move, -2.0)]) == "";
	assert run(fx, [at(fx, PointerAction.Move, 2.0)]) == "Move:B Over:B";
	const _removed: int32 = remove(fx.scene, fx.b);
	const after = dispatchPointers(fx.interactives, fx.scene, fx.camera, []);
	assert after.ok && after.value.length == 0;
}

function key(
	fixture: Fixture, pointer: int32, action: KeyAction, x: float32, code: int32,
): KeyInput {
	const pixel: Vec3 = pixelOf(fixture, x);
	return { pointer: pointer, action: action, x: pixel.x, y: pixel.y, keyCode: code, charCode: 0 };
}

function keyAt(fixture: Fixture, action: KeyAction, x: float32): KeyInput {
	return key(fixture, 0, action, x, 65);
}

function runKeys(fixture: Fixture, inputs: Readonly<Span<KeyInput>>): string {
	const events = dispatchKeys(fixture.interactives, fixture.scene, fixture.camera, inputs);
	if (!events.ok) { return "error"; }
	return told(fixture, events.value, false);
}

function focusOn(fixture: Fixture, node: NodeId3D): string {
	return told(fixture, focus(fixture.interactives, fixture.scene, node), false);
}

function blurNow(fixture: Fixture): string {
	return told(fixture, blur(fixture.interactives), false);
}

function propagating(fixture: Fixture, node: NodeId3D): void {
	setInteractive(fixture.interactives, fixture.scene, node,
		{ ...InteractiveSettings.defaults(), propagateEvents: true });
}

test "focus sends Focus, and moving it sends FocusLost to the old node before Focus to the new" {
	const fx = fixture();
	assert focusOn(fx, fx.a) == "Focus:A";
	assert hasFocus(fx.interactives, fx.a) && !hasFocus(fx.interactives, fx.b);
	assert focusOn(fx, fx.a) == "";
	assert focusOn(fx, fx.b) == "FocusLost:A Focus:B";
	assert hasFocus(fx.interactives, fx.b) && !hasFocus(fx.interactives, fx.a);
	assert blurNow(fx) == "FocusLost:B";
	assert !hasFocus(fx.interactives, fx.b);
	assert blurNow(fx) == "";
}

test "a node that cancels events refuses focus and refuses to give it up" {
	const fx = fixture();
	setInteractive(fx.interactives, fx.scene, fx.f,
		{ ...InteractiveSettings.defaults(), cancelEvents: true });
	assert focusOn(fx, fx.f) == "Focus:F";
	assert !hasFocus(fx.interactives, fx.f);
	assert focusOn(fx, fx.a) == "Focus:A";
	setInteractive(fx.interactives, fx.scene, fx.a,
		{ ...InteractiveSettings.defaults(), cancelEvents: true });
	assert focusOn(fx, fx.b) == "FocusLost:A";
	assert hasFocus(fx.interactives, fx.a) && !hasFocus(fx.interactives, fx.b);
	assert blurNow(fx) == "FocusLost:A";
	assert hasFocus(fx.interactives, fx.a);
}

test "a node that is not an interactive takes no focus" {
	const fx = fixture();
	removeInteractive(fx.interactives, fx.scene, fx.a);
	assert focusOn(fx, fx.a) == "";
	assert !hasFocus(fx.interactives, fx.a);
}

test "a push anywhere but on the focused node blurs it, per pointer push" {
	const fx = fixture();
	assert focusOn(fx, fx.a) == "Focus:A";
	assert run(fx, [at(fx, PointerAction.Push, -2.0)]) == "Push:A Over:A";
	assert hasFocus(fx.interactives, fx.a);
	assert run(fx, [second(fx, PointerAction.Push, -2.0)]) == "Push:A@1 Over:A@1";
	assert hasFocus(fx.interactives, fx.a);
	assert run(fx, [at(fx, PointerAction.Release, 2.0)]) == "Release:B Release*:A ReleaseOutside:A Out:A Over:B";
	assert hasFocus(fx.interactives, fx.a);
	assert run(fx, [second(fx, PointerAction.Push, 2.0)]) == "Push:B@1 FocusLost:A Out:A@1 Over:B@1";
	assert !hasFocus(fx.interactives, fx.a);
	assert focusOn(fx, fx.a) == "Focus:A";
	assert run(fx, [at(fx, PointerAction.Push, 4.0)]) == "FocusLost:A Out:B";
	assert !hasFocus(fx.interactives, fx.a);
}

test "key and text events go to the focused node wherever the pointer is" {
	const fx = fixture();
	assert focusOn(fx, fx.a) == "Focus:A";
	const events = dispatchKeys(fx.interactives, fx.scene, fx.camera, [
		key(fx, 0, KeyAction.Down, 2.0, 65),
		key(fx, 0, KeyAction.Text, 2.0, 0),
		key(fx, 1, KeyAction.Up, 4.0, 66),
	]);
	assert events.ok;
	if (!events.ok) { return; }
	assert told(fx, events.value, false) == "KeyDown:A TextInput:A KeyUp:A@1";
	assert events.value[0].keyCode == 65 && events.value[2].keyCode == 66;
}

test "with no focus a key goes through picking at the pointer, and nowhere over nothing" {
	const fx = fixture();
	assert runKeys(fx, [keyAt(fx, KeyAction.Down, 2.0)]) == "KeyDown:B";
	assert runKeys(fx, [keyAt(fx, KeyAction.Up, 4.0)]) == "";
	assert runKeys(fx, [key(fx, 1, KeyAction.Text, -2.0, 0)]) == "TextInput:A@1";
}

test "a focused node that propagates lets the key and the wheel on to picking" {
	const fx = fixture();
	assert focusOn(fx, fx.a) == "Focus:A";
	propagating(fx, fx.a);
	assert runKeys(fx, [keyAt(fx, KeyAction.Down, 2.0)]) == "KeyDown:A KeyDown:B";
	assert run(fx, [at(fx, PointerAction.Wheel, 2.0)]) == "Wheel:A Wheel:B";
	setInteractive(fx.interactives, fx.scene, fx.a, InteractiveSettings.defaults());
	assert run(fx, [at(fx, PointerAction.Wheel, 2.0)]) == "Wheel:A";
}

test "the wheel goes to the focused node, and a hidden focus is lost before it" {
	const fx = fixture();
	assert focusOn(fx, fx.a) == "Focus:A";
	const wheel = dispatchPointers(fx.interactives, fx.scene, fx.camera,
		[at(fx, PointerAction.Wheel, 2.0)]);
	assert wheel.ok;
	if (!wheel.ok) { return; }
	assert told(fx, wheel.value, false) == "Wheel:A";
	assert wheel.value[0].wheelDelta == 2.5;
	setVisible(fx.scene, fx.a, false);
	assert run(fx, [at(fx, PointerAction.Wheel, 2.0)]) == "FocusLost:A Wheel:B";
	assert !hasFocus(fx.interactives, fx.a);
}

test "focus is lost when the node is hidden, also through a hidden parent" {
	const fx = fixture();
	assert focusOn(fx, fx.a) == "Focus:A";
	setVisible(fx.scene, fx.a, false);
	assert run(fx, []) == "FocusLost:A";
	assert !hasFocus(fx.interactives, fx.a);
	const group: NodeId3D = addGroup(fx.scene, fx.scene.rootId(), Transform3D.identity());
	const added = addMeshNode(fx.scene, group, Transform3D.fromTranslation(vec3(-6.0, 0.0, 0.0)),
		fx.context.meshAt(0), fx.context.materialAt(0));
	if (!added.ok) { unreachable; }
	setInteractive(fx.interactives, fx.scene, added.value, InteractiveSettings.defaults());
	assert told(fx, focus(fx.interactives, fx.scene, added.value), false) == "Focus:?";
	assert runKeys(fx, []) == "";
	assert hasFocus(fx.interactives, added.value);
	setVisible(fx.scene, group, false);
	assert runKeys(fx, [keyAt(fx, KeyAction.Down, 4.0)]) == "FocusLost:?";
	assert !hasFocus(fx.interactives, added.value);
}

test "a removed or freed focused node drops focus without FocusLost" {
	const fx = fixture();
	assert focusOn(fx, fx.a) == "Focus:A";
	removeInteractive(fx.interactives, fx.scene, fx.a);
	assert !hasFocus(fx.interactives, fx.a);
	assert runKeys(fx, [keyAt(fx, KeyAction.Down, 2.0)]) == "KeyDown:B";
	assert focusOn(fx, fx.b) == "Focus:B";
	const _removed: int32 = remove(fx.scene, fx.b);
	assert runKeys(fx, []) == "";
	assert !hasFocus(fx.interactives, fx.b);
	assert run(fx, [at(fx, PointerAction.Push, 4.0)]) == "";
}

test "a captured pointer sends raw events to the capturing node and not through picking" {
	const fx = fixture();
	assert run(fx, [at(fx, PointerAction.Move, 2.0)]) == "Move:B Over:B";
	assert told(fx, startCapture(fx.interactives, fx.scene, fx.a, ANY_POINTER), false) == "";
	assert isCapturing(fx.interactives, fx.a) && !isCapturing(fx.interactives, fx.b);
	const events = dispatchPointers(fx.interactives, fx.scene, fx.camera, [
		at(fx, PointerAction.Move, -2.0),
		at(fx, PointerAction.Push, 2.0),
		at(fx, PointerAction.Release, 2.0),
		at(fx, PointerAction.Wheel, 2.0),
	]);
	assert events.ok;
	if (!events.ok) { return; }
	assert told(fx, events.value, true) == "Move:A Push:A Release:A Wheel:A";
	assert Math.abs(events.value[1].screenX - pixelOf(fx, 2.0).x) < 0.01;
	assert isOver(fx.interactives, 0, fx.b);
	const still = dispatchPointers(fx.interactives, fx.scene, fx.camera, []);
	assert still.ok && still.value.length == 0;
	assert told(fx, stopCapture(fx.interactives), false) == "CaptureCancel:A";
	assert !isCapturing(fx.interactives, fx.a);
	assert stopCapture(fx.interactives).length == 0;
	assert run(fx, [at(fx, PointerAction.Move, -2.0)]) == "Move:A Out:B Over:A";
}

test "a capture replaced by another cancels the first, and leaving the window still sends Out" {
	const fx = fixture();
	assert run(fx, [at(fx, PointerAction.Move, 2.0)]) == "Move:B Over:B";
	assert told(fx, startCapture(fx.interactives, fx.scene, fx.a, ANY_POINTER), false) == "";
	assert told(fx, startCapture(fx.interactives, fx.scene, fx.f, ANY_POINTER), false) ==
		"CaptureCancel:A";
	assert run(fx, [at(fx, PointerAction.Leave, 2.0)]) == "Out:B";
	assert isCapturing(fx.interactives, fx.f);
}

test "a capture bound to one pointer leaves the other pointer to picking" {
	const fx = fixture();
	assert told(fx, startCapture(fx.interactives, fx.scene, fx.a, 1), false) == "";
	assert run(fx, [at(fx, PointerAction.Move, 2.0), second(fx, PointerAction.Move, 2.0)]) ==
		"Move:B Over:B Move:A@1";
	assert runKeys(fx, [key(fx, 1, KeyAction.Down, 2.0, 7), key(fx, 0, KeyAction.Down, 2.0, 8)]) ==
		"KeyDown:A@1 KeyDown:B";
}

test "a capturing node that propagates lets the event on to picking; the capture beats focus" {
	const fx = fixture();
	assert focusOn(fx, fx.b) == "Focus:B";
	assert told(fx, startCapture(fx.interactives, fx.scene, fx.a, ANY_POINTER), false) == "";
	assert runKeys(fx, [keyAt(fx, KeyAction.Down, 2.0)]) == "KeyDown:A";
	propagating(fx, fx.a);
	assert runKeys(fx, [keyAt(fx, KeyAction.Down, -2.0)]) == "KeyDown:A KeyDown:B";
	assert run(fx, [at(fx, PointerAction.Move, 2.0)]) == "Move:A Move:B Over:B";
}

test "a removed capturing node ends the capture without CaptureCancel" {
	const fx = fixture();
	assert told(fx, startCapture(fx.interactives, fx.scene, fx.a, ANY_POINTER), false) == "";
	removeInteractive(fx.interactives, fx.scene, fx.a);
	assert !isCapturing(fx.interactives, fx.a);
	assert run(fx, [at(fx, PointerAction.Move, 2.0)]) == "Move:B Over:B";
	assert told(fx, startCapture(fx.interactives, fx.scene, fx.b, ANY_POINTER), false) == "";
	const _removed: int32 = remove(fx.scene, fx.b);
	assert run(fx, [at(fx, PointerAction.Move, 4.0)]) == "";
	assert !isCapturing(fx.interactives, fx.b);
}
