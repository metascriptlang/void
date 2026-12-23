import { MouseButton } from "../../platform/appEvent";
import { Scene3D, NodeId3D, NodeFlag } from "../scene";
import { InteractiveEvent, InteractiveEventKind, plainEvent } from "./events";

struct Pressed {
	node: NodeId3D;
	button: MouseButton;
}

export interface PointerState {
	pointer: int32;
	x: float32;
	y: float32;
	moved: boolean;
	out: boolean;
	over: Vec<NodeId3D>;
	pushed: Vec<NodeId3D>;
	pressed: Vec<Pressed>;
}

export function eventOf(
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

export function outFrom(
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

export function press(this state: PointerState, node: NodeId3D, button: MouseButton): void {
	state.release(node);
	state.pressed.push({ node: node, button: button });
}

export function release(this state: PointerState, node: NodeId3D): void {
	for (let i = 0; i < (state.pressed.length as int32); i++) {
		if (sameNode(state.pressed[i].node, node)) {
			state.pressed.splice(i, 1);
			return;
		}
	}
}

export function pressedButton(this state: PointerState, node: NodeId3D): MouseButton {
	for (const pressed of state.pressed) {
		if (sameNode(pressed.node, node)) { return pressed.button; }
	}
	return MouseButton.Invalid;
}

export function forget(this state: PointerState, node: NodeId3D): void {
	const over: int32 = indexOfNode(state.over, node);
	if (over >= 0) { state.over.splice(over, 1); }
	const pushed: int32 = indexOfNode(state.pushed, node);
	if (pushed >= 0) { state.pushed.splice(pushed, 1); }
	state.release(node);
}

export function forgetGone(this state: PointerState, scene: Scene3D): void {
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

export function stillPickable(scene: Scene3D, node: NodeId3D): boolean {
	return scene.isLive(node) && scene.flags[node.index].has(NodeFlag.Pickable);
}

export function indexOfNode(nodes: Readonly<Span<NodeId3D>>, node: NodeId3D): int32 {
	for (let i = 0; i < (nodes.length as int32); i++) {
		if (sameNode(nodes[i], node)) { return i; }
	}
	return -1;
}

export function sameNode(a: NodeId3D, b: NodeId3D): boolean {
	return a.scene == b.scene && a.index == b.index && a.generation == b.generation;
}
