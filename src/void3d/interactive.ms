import { Vec3, vec3 } from "../math/math3d";
import { MouseButton, MouseCursor } from "../platform/appEvent";
import { CameraView, rayFromScreen } from "./camera";
import { LowResView } from "./blit";
import { Ray } from "./ray";
import { DEFAULT_LAYERS } from "./layers";
import { PickHit, PickError, pickEachOn } from "./pick";
import { Scene3D, NodeId3D, NodeFlag, setPickable } from "./scene";

export struct InteractiveSettings {
	priority: int32;
	cursor: MouseCursor;
	propagateEvents: boolean;
	cancelEvents: boolean;
	enableRightButton: boolean;
}

export function defaults(this typeof InteractiveSettings): InteractiveSettings {
	return {
		priority: 0,
		cursor: MouseCursor.PointingHand,
		propagateEvents: false,
		cancelEvents: false,
		enableRightButton: false,
	};
}

export enum PointerAction {
	Move,
	Push,
	Release,
	Wheel,
	Leave,
}

export struct PointerInput {
	pointer: int32;
	action: PointerAction;
	x: float32;
	y: float32;
	button: MouseButton;
	wheelDelta: float32;
}

export enum InteractiveEventKind {
	Over,
	Out,
	Push,
	Release,
	ReleaseOutside,
	Click,
	Move,
	Wheel,
	Check,
}

export struct InteractiveEvent {
	kind: InteractiveEventKind;
	target: NodeId3D;
	pointer: int32;
	button: MouseButton;
	wheelDelta: float32;
	point: Vec3;
	outside: boolean;
}

export struct PointerCamera {
	view: CameraView;
	blit: LowResView;
	originTopLeft: boolean;
	width: float32;
	height: float32;
}

struct InteractiveEntry {
	node: NodeId3D;
	settings: InteractiveSettings;
}

struct Pressed {
	node: NodeId3D;
	button: MouseButton;
}

interface PointerState {
	pointer: int32;
	x: float32;
	y: float32;
	moved: boolean;
	out: boolean;
	over: Vec<NodeId3D>;
	pushed: Vec<NodeId3D>;
	pressed: Vec<Pressed>;
}

export interface Interactives {
	entries: Vec<InteractiveEntry>;
	pointers: Vec<PointerState>;
	defaultCursor: MouseCursor;
}

export function create(this typeof Interactives): Interactives {
	return { entries: [], pointers: [], defaultCursor: MouseCursor.Default };
}

export function setInteractive(
	interactives: Interactives,
	scene: Scene3D,
	node: NodeId3D,
	settings: InteractiveSettings,
): void {
	setPickable(scene, node, true);
	const at: int32 = interactives.entryOf(node);
	if (at >= 0) {
		interactives.entries[at].settings = settings;
	} else {
		interactives.entries.push({ node: node, settings: settings });
	}
}

export function removeInteractive(
	interactives: Interactives,
	scene: Scene3D,
	node: NodeId3D,
): void {
	setPickable(scene, node, false);
	const at: int32 = interactives.entryOf(node);
	if (at >= 0) { interactives.entries.splice(at, 1); }
	for (const state of interactives.pointers) { state.forget(node); }
}

export function cursorOf(this interactives: Interactives, pointer: int32): MouseCursor {
	for (const state of interactives.pointers) {
		if (state.pointer != pointer) { continue; }
		if (state.over.length > 0) { return interactives.settingsOf(state.over[0]).cursor; }
	}
	return interactives.defaultCursor;
}

export function isOver(this interactives: Interactives, pointer: int32, node: NodeId3D): boolean {
	for (const state of interactives.pointers) {
		if (state.pointer == pointer) { return indexOfNode(state.over, node) >= 0; }
	}
	return false;
}

// PENDING3D: interactive-state-per-pointer
export function dispatchPointers(
	interactives: Interactives,
	scene: Scene3D,
	camera: Readonly<PointerCamera>,
	inputs: Readonly<Span<PointerInput>>,
): Result<Vec<InteractiveEvent>, PickError> {
	scene.requireOpen("dispatchPointers");
	let events: Vec<InteractiveEvent> = [];
	for (const state of interactives.pointers) {
		state.moved = false;
		state.forgetGone(scene);
	}
	for (const input of inputs) {
		const state: PointerState = interactives.pointerOf(input.pointer);
		if (input.action == PointerAction.Leave) {
			state.out = true;
			state.outFrom(0, input.button, events);
			continue;
		}
		if (input.action != PointerAction.Wheel) {
			state.out = false;
			state.x = input.x;
			state.y = input.y;
		}
		if (input.action == PointerAction.Move) { state.moved = true; }
		const _emitted = try interactives.emit(
			scene, camera, state, kindOf(input.action), input, events,
		);
	}
	for (const state of interactives.pointers) {
		if (state.moved || state.out) { continue; }
		const check: PointerInput = {
			pointer: state.pointer,
			action: PointerAction.Move,
			x: state.x,
			y: state.y,
			button: MouseButton.Left,
			wheelDelta: 0.0,
		};
		const _checked = try interactives.emit(
			scene, camera, state, InteractiveEventKind.Check, check, events,
		);
	}
	return Result.ok(move events);
}

function emit(
	this interactives: Interactives,
	scene: Scene3D,
	camera: Readonly<PointerCamera>,
	state: PointerState,
	kind: InteractiveEventKind,
	input: Readonly<PointerInput>,
	ref events: Vec<InteractiveEvent>,
): Result<void, PickError> {
	const hits: Vec<PickHit> = try interactives.rankedHits(scene, camera, input.x, input.y);
	const checkOver: boolean =
		kind == InteractiveEventKind.Move || kind == InteractiveEventKind.Check;
	let fillOver: boolean = checkOver;
	let overIndex: int32 = 0;
	let entered: Vec<PickHit> = [];
	for (const hit of hits) {
		const settings: InteractiveSettings = interactives.settingsOf(hit.owner);
		state.deliver(settings, kind, hit, input, events);
		if (settings.cancelEvents) { continue; }
		if (checkOver && fillOver) {
			const at: int32 = indexOfNode(state.over, hit.owner);
			if (at < 0) {
				entered.push(hit);
				state.over.splice(overIndex, 0, hit.owner);
			} else {
				state.over.splice(at, 1);
				state.over.splice(overIndex, 0, hit.owner);
			}
			overIndex = overIndex + 1;
			fillOver = settings.propagateEvents;
		} else if (kind == InteractiveEventKind.Push) {
			state.pushed.push(hit.owner);
		} else if (kind == InteractiveEventKind.Release) {
			const at: int32 = indexOfNode(state.pushed, hit.owner);
			if (at >= 0) { state.pushed.splice(at, 1); }
		}
		if (!settings.propagateEvents) { break; }
	}
	if (checkOver) {
		state.outFrom(overIndex, input.button, events);
		for (const hit of entered) {
			events.push({
				...state.eventOf(InteractiveEventKind.Over, hit.owner, input.button),
				point: hit.point,
			});
		}
	}
	if (kind == InteractiveEventKind.Release) {
		for (const node of state.pushed) {
			const settings: InteractiveSettings = interactives.settingsOf(node);
			if (settings.enableRightButton || input.button == MouseButton.Left) {
				events.push({
					...state.eventOf(InteractiveEventKind.Release, node, input.button),
					outside: true,
				});
				if (state.pressedButton(node) == input.button) {
					events.push(state.eventOf(
						InteractiveEventKind.ReleaseOutside, node, input.button,
					));
				}
			}
			state.release(node);
		}
		state.pushed = [];
	}
	return Result.ok(null);
}

function deliver(
	this state: PointerState,
	settings: Readonly<InteractiveSettings>,
	kind: InteractiveEventKind,
	hit: Readonly<PickHit>,
	input: Readonly<PointerInput>,
	ref events: Vec<InteractiveEvent>,
): void {
	const event: InteractiveEvent = {
		...state.eventOf(kind, hit.owner, input.button),
		wheelDelta: input.wheelDelta,
		point: hit.point,
	};
	const counted: boolean = settings.enableRightButton || input.button == MouseButton.Left;
	match (kind) {
		InteractiveEventKind.Push => {
			if (!counted) { return; }
			state.press(hit.owner, input.button);
			events.push(event);
			if (settings.cancelEvents) { state.release(hit.owner); }
		},
		InteractiveEventKind.Release => {
			if (counted) {
				events.push(event);
				if (state.pressedButton(hit.owner) == input.button) {
					events.push({ ...event, kind: InteractiveEventKind.Click });
				}
			}
			state.release(hit.owner);
		},
		InteractiveEventKind.Move => { events.push(event); },
		InteractiveEventKind.Check => { events.push(event); },
		InteractiveEventKind.Wheel => { events.push(event); },
		InteractiveEventKind.Over => { stopOnKind(kind); },
		InteractiveEventKind.Out => { stopOnKind(kind); },
		InteractiveEventKind.ReleaseOutside => { stopOnKind(kind); },
		InteractiveEventKind.Click => { stopOnKind(kind); },
	}
}

function kindOf(action: PointerAction): InteractiveEventKind {
	return match (action) {
		PointerAction.Move => InteractiveEventKind.Move,
		PointerAction.Push => InteractiveEventKind.Push,
		PointerAction.Release => InteractiveEventKind.Release,
		PointerAction.Wheel => InteractiveEventKind.Wheel,
		PointerAction.Leave => InteractiveEventKind.Out,
	};
}

function outFrom(
	this state: PointerState,
	from: int32,
	button: MouseButton,
	ref events: Vec<InteractiveEvent>,
): void {
	while ((state.over.length as int32) > from) {
		const last: int32 = (state.over.length as int32) - 1;
		events.push(state.eventOf(InteractiveEventKind.Out, state.over[last], button));
		state.over.splice(last, 1);
	}
}

function stopOnKind(kind: InteractiveEventKind): void {
	console.log(`void3d: a pointer brings no ${kind.toString()} input`);
	unreachable;
}

function rankedHits(
	this interactives: Interactives,
	scene: Scene3D,
	camera: Readonly<PointerCamera>,
	x: float32,
	y: float32,
): Result<Vec<PickHit>, PickError> {
	let ranked: Vec<PickHit> = [];
	if (x < 0.0 || y < 0.0 || x > camera.width || y > camera.height) {
		return Result.ok(move ranked);
	}
	const ray: Ray = camera.view.rayFromScreen(x, y, camera.blit, camera.originTopLeft);
	const hits: Vec<PickHit> = try pickEachOn(scene, ray, DEFAULT_LAYERS);
	let top: int32 = 0;
	for (let i = 0; i < (hits.length as int32); i++) {
		const priority: int32 = interactives.settingsOf(hits[i].owner).priority;
		if (i == 0 || priority > top) { top = priority; }
	}
	for (const hit of hits) {
		if (interactives.settingsOf(hit.owner).priority != top) { continue; }
		let at: int32 = ranked.length as int32;
		while (at > 0 && ranked[at - 1].distance > hit.distance) { at = at - 1; }
		ranked.splice(at, 0, hit);
	}
	return Result.ok(move ranked);
}

function settingsOf(this interactives: Interactives, node: NodeId3D): InteractiveSettings {
	const at: int32 = interactives.entryOf(node);
	return at >= 0 ? interactives.entries[at].settings : InteractiveSettings.defaults();
}

function entryOf(this interactives: Interactives, node: NodeId3D): int32 {
	for (let i = 0; i < (interactives.entries.length as int32); i++) {
		if (sameNode(interactives.entries[i].node, node)) { return i; }
	}
	return -1;
}

function pointerOf(this interactives: Interactives, pointer: int32): PointerState {
	for (const state of interactives.pointers) {
		if (state.pointer == pointer) { return state; }
	}
	const state: PointerState = {
		pointer: pointer,
		x: -1.0,
		y: -1.0,
		moved: false,
		out: false,
		over: [],
		pushed: [],
		pressed: [],
	};
	interactives.pointers.push(state);
	return state;
}

function eventOf(
	this state: PointerState,
	kind: InteractiveEventKind,
	node: NodeId3D,
	button: MouseButton,
): InteractiveEvent {
	return {
		kind: kind,
		target: node,
		pointer: state.pointer,
		button: button,
		wheelDelta: 0.0,
		point: vec3(0.0, 0.0, 0.0),
		outside: false,
	};
}

function press(this state: PointerState, node: NodeId3D, button: MouseButton): void {
	state.release(node);
	state.pressed.push({ node: node, button: button });
}

function release(this state: PointerState, node: NodeId3D): void {
	for (let i = 0; i < (state.pressed.length as int32); i++) {
		if (sameNode(state.pressed[i].node, node)) {
			state.pressed.splice(i, 1);
			return;
		}
	}
}

function pressedButton(this state: PointerState, node: NodeId3D): MouseButton {
	for (const pressed of state.pressed) {
		if (sameNode(pressed.node, node)) { return pressed.button; }
	}
	return MouseButton.Invalid;
}

function forget(this state: PointerState, node: NodeId3D): void {
	const over: int32 = indexOfNode(state.over, node);
	if (over >= 0) { state.over.splice(over, 1); }
	const pushed: int32 = indexOfNode(state.pushed, node);
	if (pushed >= 0) { state.pushed.splice(pushed, 1); }
	state.release(node);
}

function forgetGone(this state: PointerState, scene: Scene3D): void {
	let gone: Vec<NodeId3D> = [];
	for (const node of state.over) {
		if (!stillPickable(scene, node)) { gone.push(node); }
	}
	for (const node of state.pushed) {
		if (!stillPickable(scene, node)) { gone.push(node); }
	}
	for (const pressed of state.pressed) {
		if (!stillPickable(scene, pressed.node)) { gone.push(pressed.node); }
	}
	for (const node of gone) { state.forget(node); }
}

function stillPickable(scene: Scene3D, node: NodeId3D): boolean {
	return scene.isLive(node) && scene.nodes[node.index].flags.has(NodeFlag.Pickable);
}

function indexOfNode(nodes: Readonly<Span<NodeId3D>>, node: NodeId3D): int32 {
	for (let i = 0; i < (nodes.length as int32); i++) {
		if (sameNode(nodes[i], node)) { return i; }
	}
	return -1;
}

function sameNode(a: NodeId3D, b: NodeId3D): boolean {
	return a.scene == b.scene && a.index == b.index && a.generation == b.generation;
}
