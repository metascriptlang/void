import { MouseButton } from "../../platform/appEvent";
import { stop } from "../stop";
import { rayFromScreen } from "../camera";
import { DEFAULT_LAYERS } from "../layers";
import { PickHit, PickError, pickEachOn } from "../pick";
import { Ray } from "../ray";
import { Scene3D, NO_NODE_3D } from "../scene";
import {
	InteractiveEvent, InteractiveEventKind, InteractiveSettings, KeyAction, KeyInput, PointerAction,
	PointerCamera, PointerInput,
} from "./events";
import { PointerState } from "./pointerState";
import { Interactives } from "./registry";
import { addShapeHits, refined, shapedNodes } from "./shapes";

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
		const kind: InteractiveEventKind = kindOf(input.action);
		if (interactives.consumedByCapture(state, kind, input, events)) { continue; }
		const _emitted = try interactives.emit(scene, camera, state, kind, input, events);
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
	if (interactives.consumedByFocus(state, kind, input, events)) { return Result.ok(null); }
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
			const at: int32 = state.over.indexOf(hit.owner) as int32;
			if (at < 0) { entered.push(hit); } else { state.over.splice(at, 1); }
			state.over.splice(overIndex, 0, hit.owner);
			overIndex = overIndex + 1;
			fillOver = settings.propagateEvents;
		} else if (kind == InteractiveEventKind.Push) {
			state.pushed.push(hit.owner);
		} else if (kind == InteractiveEventKind.Release) {
			const at: int32 = state.pushed.indexOf(hit.owner) as int32;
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
		interactives.releaseOutside(state, input.button, events);
	}
	return Result.ok(null);
}

function consumedByFocus(
	this interactives: Interactives,
	state: PointerState,
	kind: InteractiveEventKind,
	input: Readonly<PointerInput>,
	ref events: Vec<InteractiveEvent>,
): boolean {
	const focusable: boolean = kind == InteractiveEventKind.Wheel ||
		kind == InteractiveEventKind.KeyDown || kind == InteractiveEventKind.KeyUp ||
		kind == InteractiveEventKind.TextInput;
	if (!focusable || interactives.focused.index == NO_NODE_3D) { return false; }
	events.push({
		...state.eventOf(kind, interactives.focused, input.button),
		wheelDelta: input.wheelDelta,
	});
	const settings: InteractiveSettings = interactives.settingsOf(interactives.focused);
	return !settings.propagateEvents && !settings.cancelEvents;
}

function releaseOutside(
	this interactives: Interactives,
	state: PointerState,
	button: MouseButton,
	ref events: Vec<InteractiveEvent>,
): void {
	for (const node of state.pushed) {
		const settings: InteractiveSettings = interactives.settingsOf(node);
		if (settings.enableRightButton || button == MouseButton.Left) {
			events.push({
				...state.eventOf(InteractiveEventKind.Release, node, button),
				outside: true,
			});
			if (state.pressedButton(node) == button) {
				events.push(state.eventOf(InteractiveEventKind.ReleaseOutside, node, button));
			}
		}
		state.release(node);
	}
	state.pushed = [];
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
		InteractiveEventKind.Move | InteractiveEventKind.Check | InteractiveEventKind.Wheel |
			InteractiveEventKind.KeyDown | InteractiveEventKind.KeyUp |
			InteractiveEventKind.TextInput => { events.push(event); },
		InteractiveEventKind.Focus | InteractiveEventKind.FocusLost |
			InteractiveEventKind.CaptureCancel | InteractiveEventKind.Over |
			InteractiveEventKind.Out | InteractiveEventKind.ReleaseOutside |
			InteractiveEventKind.Click => { stopOnKind(kind); },
	}
}

function stopOnKind(kind: InteractiveEventKind): void {
	stop(`a hit is never delivered as ${kind.toString()}`);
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
	const ray: Ray = camera.view.rayFromScreen(x, y, camera.blit);
	let hits: Vec<PickHit> = try pickEachOn(scene, ray, DEFAULT_LAYERS, interactives.shapedNodes());
	interactives.addShapeHits(scene, ray, hits);
	let top: int32 = 0;
	for (let i = 0; i < (hits.length as int32); i++) {
		const priority: int32 = interactives.settingsOf(hits[i].owner).priority;
		if (i == 0 || priority > top) { top = priority; }
	}
	for (const hit of hits) {
		if (interactives.settingsOf(hit.owner).priority != top) { continue; }
		const placed: PickHit = interactives.refined(scene, ray, hit);
		let at: int32 = ranked.length as int32;
		while (at > 0 && ranked[at - 1].distance > placed.distance) { at = at - 1; }
		ranked.splice(at, 0, placed);
	}
	return Result.ok(move ranked);
}
