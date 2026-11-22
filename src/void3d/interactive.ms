import { Vec3, vec3 } from "../math/math3d";
import { MouseButton, MouseCursor } from "../platform/appEvent";
import { CameraView, rayFromScreen } from "./camera";
import { LowResView } from "./blit";
import { Ray } from "./ray";
import { DEFAULT_LAYERS } from "./layers";
import { PickHit, PickError, pickEachOn } from "./pick";
import { Scene3D, NodeId3D, NodeFlag, NO_NODE_ID, NO_NODE_3D, setPickable } from "./scene";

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

export const ANY_POINTER: int32 = -1;

export enum KeyAction {
	Down,
	Up,
	Text,
}

export struct KeyInput {
	pointer: int32;
	action: KeyAction;
	x: float32;
	y: float32;
	keyCode: int32;
	charCode: int32;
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
	Focus,
	FocusLost,
	KeyDown,
	KeyUp,
	TextInput,
	CaptureCancel,
}

export struct InteractiveEvent {
	kind: InteractiveEventKind;
	target: NodeId3D;
	pointer: int32;
	button: MouseButton;
	wheelDelta: float32;
	point: Vec3;
	outside: boolean;
	keyCode: int32;
	charCode: int32;
	screenX: float32;
	screenY: float32;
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
	focused: NodeId3D;
	capture: NodeId3D;
	capturePointer: int32;
}

export function create(this typeof Interactives): Interactives {
	return {
		entries: [],
		pointers: [],
		defaultCursor: MouseCursor.Default,
		focused: NO_NODE_ID,
		capture: NO_NODE_ID,
		capturePointer: ANY_POINTER,
	};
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
	if (sameNode(interactives.focused, node)) { interactives.focused = NO_NODE_ID; }
	if (sameNode(interactives.capture, node)) { interactives.capture = NO_NODE_ID; }
}

export function hasFocus(this interactives: Interactives, node: NodeId3D): boolean {
	return interactives.focused.index != NO_NODE_3D && sameNode(interactives.focused, node);
}

export function isCapturing(this interactives: Interactives, node: NodeId3D): boolean {
	return interactives.capture.index != NO_NODE_3D && sameNode(interactives.capture, node);
}

export function focus(
	this interactives: Interactives,
	scene: Scene3D,
	node: NodeId3D,
): Vec<InteractiveEvent> {
	scene.requireOpen("focus");
	let events: Vec<InteractiveEvent> = [];
	if (interactives.hasFocus(node)) { return events; }
	if (interactives.entryOf(node) < 0 || !stillPickable(scene, node)) { return events; }
	if (interactives.focused.index != NO_NODE_3D) {
		interactives.blurInto(events);
		if (interactives.focused.index != NO_NODE_3D) { return events; }
	}
	events.push(plainEvent(InteractiveEventKind.Focus, node, ANY_POINTER));
	if (!interactives.settingsOf(node).cancelEvents) { interactives.focused = node; }
	return events;
}

export function blur(this interactives: Interactives): Vec<InteractiveEvent> {
	let events: Vec<InteractiveEvent> = [];
	interactives.blurInto(events);
	return events;
}

export function startCapture(
	this interactives: Interactives,
	scene: Scene3D,
	node: NodeId3D,
	pointer: int32,
): Vec<InteractiveEvent> {
	scene.requireOpen("startCapture");
	if (interactives.entryOf(node) < 0 || !stillPickable(scene, node)) {
		stopOnUnregistered("startCapture", node);
	}
	let events: Vec<InteractiveEvent> = [];
	interactives.cancelCapture(events);
	interactives.capture = node;
	interactives.capturePointer = pointer;
	return events;
}

export function stopCapture(this interactives: Interactives): Vec<InteractiveEvent> {
	let events: Vec<InteractiveEvent> = [];
	interactives.cancelCapture(events);
	return events;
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
	let focusChecked: boolean = false;
	interactives.dropGone(scene);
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
		if (input.action == PointerAction.Wheel && !focusChecked) {
			focusChecked = true;
			interactives.checkFocus(scene, events);
		}
		if (input.action != PointerAction.Wheel) {
			state.out = false;
			state.x = input.x;
			state.y = input.y;
		}
		if (input.action == PointerAction.Move) { state.moved = true; }
		if (interactives.consumedByCapture(state, kindOf(input.action), input, events)) { continue; }
		const _emitted = try interactives.emit(
			scene, camera, state, kindOf(input.action), input, events,
		);
	}
	if (!focusChecked) { interactives.checkFocus(scene, events); }
	for (const state of interactives.pointers) {
		if (interactives.capture.index != NO_NODE_3D) { break; }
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

export function dispatchKeys(
	interactives: Interactives,
	scene: Scene3D,
	camera: Readonly<PointerCamera>,
	inputs: Readonly<Span<KeyInput>>,
): Result<Vec<InteractiveEvent>, PickError> {
	scene.requireOpen("dispatchKeys");
	interactives.dropGone(scene);
	let events: Vec<InteractiveEvent> = [];
	let focusChecked: boolean = false;
	for (const input of inputs) {
		const state: PointerState = interactives.pointerOf(input.pointer);
		if (!focusChecked) {
			focusChecked = true;
			interactives.checkFocus(scene, events);
		}
		const kind: InteractiveEventKind = kindOfKey(input.action);
		const at: PointerInput = pointerAt(input);
		const from: int32 = events.length as int32;
		if (!interactives.consumedByCapture(state, kind, at, events)) {
			const _emitted = try interactives.emit(scene, camera, state, kind, at, events);
		}
		for (let i = from; i < (events.length as int32); i++) {
			events[i].keyCode = input.keyCode;
			events[i].charCode = input.charCode;
		}
	}
	if (!focusChecked) { interactives.checkFocus(scene, events); }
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
	const focusable: boolean = kind == InteractiveEventKind.Wheel ||
		kind == InteractiveEventKind.KeyDown || kind == InteractiveEventKind.KeyUp ||
		kind == InteractiveEventKind.TextInput;
	if (focusable && interactives.focused.index != NO_NODE_3D) {
		const settings: InteractiveSettings = interactives.settingsOf(interactives.focused);
		events.push({
			...state.eventOf(kind, interactives.focused, input.button),
			wheelDelta: input.wheelDelta,
		});
		if (!settings.propagateEvents && !settings.cancelEvents) { return Result.ok(null); }
	}
	const hits: Vec<PickHit> = try interactives.rankedHits(scene, camera, input.x, input.y);
	let cancelFocus: boolean = kind == InteractiveEventKind.Push;
	const checkOver: boolean =
		kind == InteractiveEventKind.Move || kind == InteractiveEventKind.Check;
	let fillOver: boolean = checkOver;
	let overIndex: int32 = 0;
	let entered: Vec<PickHit> = [];
	for (const hit of hits) {
		const settings: InteractiveSettings = interactives.settingsOf(hit.owner);
		state.deliver(settings, kind, hit, input, events);
		if (settings.cancelEvents) { continue; }
		if (cancelFocus && interactives.hasFocus(hit.owner)) { cancelFocus = false; }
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
	if (cancelFocus) { interactives.blurInto(events); }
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
		InteractiveEventKind.KeyDown => { events.push(event); },
		InteractiveEventKind.KeyUp => { events.push(event); },
		InteractiveEventKind.TextInput => { events.push(event); },
		InteractiveEventKind.Focus => { stopOnKind(kind); },
		InteractiveEventKind.FocusLost => { stopOnKind(kind); },
		InteractiveEventKind.CaptureCancel => { stopOnKind(kind); },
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

function kindOfKey(action: KeyAction): InteractiveEventKind {
	return match (action) {
		KeyAction.Down => InteractiveEventKind.KeyDown,
		KeyAction.Up => InteractiveEventKind.KeyUp,
		KeyAction.Text => InteractiveEventKind.TextInput,
	};
}

function pointerAt(input: Readonly<KeyInput>): PointerInput {
	return {
		pointer: input.pointer,
		action: PointerAction.Move,
		x: input.x,
		y: input.y,
		button: MouseButton.Left,
		wheelDelta: 0.0,
	};
}

function blurInto(this interactives: Interactives, ref events: Vec<InteractiveEvent>): void {
	if (interactives.focused.index == NO_NODE_3D) { return; }
	const node: NodeId3D = interactives.focused;
	events.push(plainEvent(InteractiveEventKind.FocusLost, node, ANY_POINTER));
	if (!interactives.settingsOf(node).cancelEvents) { interactives.focused = NO_NODE_ID; }
}

function checkFocus(
	this interactives: Interactives,
	scene: Scene3D,
	ref events: Vec<InteractiveEvent>,
): void {
	if (interactives.focused.index == NO_NODE_3D) { return; }
	if (!shownUnderRoot(scene, interactives.focused)) { interactives.blurInto(events); }
}

function shownUnderRoot(scene: Scene3D, node: NodeId3D): boolean {
	let at: int32 = node.index;
	while (scene.nodes[at].parent != NO_NODE_3D) {
		if (!scene.nodes[at].flags.has(NodeFlag.Visible)) { return false; }
		at = scene.nodes[at].parent;
	}
	return true;
}

function dropGone(this interactives: Interactives, scene: Scene3D): void {
	if (interactives.focused.index != NO_NODE_3D && !stillPickable(scene, interactives.focused)) {
		interactives.focused = NO_NODE_ID;
	}
	if (interactives.capture.index != NO_NODE_3D && !stillPickable(scene, interactives.capture)) {
		interactives.capture = NO_NODE_ID;
	}
}

function cancelCapture(this interactives: Interactives, ref events: Vec<InteractiveEvent>): void {
	if (interactives.capture.index == NO_NODE_3D) { return; }
	events.push(plainEvent(
		InteractiveEventKind.CaptureCancel, interactives.capture, interactives.capturePointer,
	));
	interactives.capture = NO_NODE_ID;
}

function consumedByCapture(
	this interactives: Interactives,
	state: PointerState,
	kind: InteractiveEventKind,
	input: Readonly<PointerInput>,
	ref events: Vec<InteractiveEvent>,
): boolean {
	if (interactives.capture.index == NO_NODE_3D) { return false; }
	if (interactives.capturePointer != ANY_POINTER && interactives.capturePointer != input.pointer) {
		return false;
	}
	events.push({
		...state.eventOf(kind, interactives.capture, input.button),
		wheelDelta: input.wheelDelta,
		screenX: input.x,
		screenY: input.y,
	});
	return !interactives.settingsOf(interactives.capture).propagateEvents;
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
	console.log(`void3d: a hit is never delivered as ${kind.toString()}`);
	unreachable;
}

function stopOnUnregistered(call: string, node: NodeId3D): void {
	console.log(`void3d: ${call} needs a live interactive node, got index ${node.index}`);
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
		...plainEvent(kind, node, state.pointer),
		button: button,
		screenX: state.x,
		screenY: state.y,
	};
}

function plainEvent(
	kind: InteractiveEventKind,
	node: NodeId3D,
	pointer: int32,
): InteractiveEvent {
	return {
		kind: kind,
		target: node,
		pointer: pointer,
		button: MouseButton.Left,
		wheelDelta: 0.0,
		point: vec3(0.0, 0.0, 0.0),
		outside: false,
		keyCode: 0,
		charCode: 0,
		screenX: 0.0,
		screenY: 0.0,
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
