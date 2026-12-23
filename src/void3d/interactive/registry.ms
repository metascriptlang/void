import { MouseCursor } from "../../platform/appEvent";
import { Scene3D, NodeId3D, NodeFlag, NO_NODE_ID, NO_NODE_3D, setPickable } from "../scene";
import {
	ANY_POINTER, InteractiveEvent, InteractiveEventKind, InteractiveSettings, PointerInput,
	plainEvent,
} from "./events";
import { PointerState, indexOfNode, sameNode, stillPickable } from "./pointerState";

struct InteractiveEntry {
	node: NodeId3D;
	settings: InteractiveSettings;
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

function stopOnUnregistered(call: string, node: NodeId3D): void {
	console.log(`void3d: ${call} needs a live interactive node, got index ${node.index}`);
	unreachable;
}

export function blurInto(this interactives: Interactives, ref events: Vec<InteractiveEvent>): void {
	if (interactives.focused.index == NO_NODE_3D) { return; }
	const node: NodeId3D = interactives.focused;
	events.push(plainEvent(InteractiveEventKind.FocusLost, node, ANY_POINTER));
	if (!interactives.settingsOf(node).cancelEvents) { interactives.focused = NO_NODE_ID; }
}

export function checkFocus(
	this interactives: Interactives,
	scene: Scene3D,
	ref events: Vec<InteractiveEvent>,
): void {
	if (interactives.focused.index == NO_NODE_3D) { return; }
	if (!shownUnderRoot(scene, interactives.focused)) { interactives.blurInto(events); }
}

function shownUnderRoot(scene: Scene3D, node: NodeId3D): boolean {
	let at: int32 = node.index;
	while (scene.parents[at] != NO_NODE_3D) {
		if (!scene.flags[at].has(NodeFlag.Visible)) { return false; }
		at = scene.parents[at];
	}
	return true;
}

export function dropGone(this interactives: Interactives, scene: Scene3D): void {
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

export function consumedByCapture(
	this interactives: Interactives,
	state: PointerState,
	kind: InteractiveEventKind,
	input: Readonly<PointerInput>,
	ref events: Vec<InteractiveEvent>,
): boolean {
	if (interactives.capture.index == NO_NODE_3D) { return false; }
	const captured: int32 = interactives.capturePointer;
	if (captured != ANY_POINTER && captured != input.pointer) { return false; }
	events.push({
		...state.eventOf(kind, interactives.capture, input.button),
		wheelDelta: input.wheelDelta,
		screenX: input.x,
		screenY: input.y,
	});
	return !interactives.settingsOf(interactives.capture).propagateEvents;
}

export function settingsOf(this interactives: Interactives, node: NodeId3D): InteractiveSettings {
	const at: int32 = interactives.entryOf(node);
	return at >= 0 ? interactives.entries[at].settings : InteractiveSettings.defaults();
}

function entryOf(this interactives: Interactives, node: NodeId3D): int32 {
	for (let i = 0; i < (interactives.entries.length as int32); i++) {
		if (sameNode(interactives.entries[i].node, node)) { return i; }
	}
	return -1;
}

export function pointerOf(this interactives: Interactives, pointer: int32): PointerState {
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
