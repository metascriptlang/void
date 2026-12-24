import { Vec3, vec3 } from "../../math/math3d";
import { MouseButton, MouseCursor } from "../../platform/appEvent";
import { LowResView } from "../blit";
import { CameraView } from "../camera";
import { Ray } from "../ray";
import { NodeId3D } from "../scene";

// How far along `ray` a shape is met, negative for a miss: any collider here over its own values,
// in the node's own space.
export type HitShape = (ray: Ray) => float32;

export struct InteractiveSettings {
	priority: int32;
	cursor: MouseCursor;
	propagateEvents: boolean;
	cancelEvents: boolean;
	enableRightButton: boolean;
	// Heaps' Interactive.shape: what a pointer meets in place of the node's meshes, which it then
	// passes through; the node needs none. Null meets the meshes.
	shape: HitShape | null;
	// Heaps' preciseShape: where several are met, how near this one is; unmet, it stands behind the
	// others.
	preciseShape: HitShape | null;
}

export function defaults(this typeof InteractiveSettings): InteractiveSettings {
	return {
		priority: 0,
		cursor: MouseCursor.PointingHand,
		propagateEvents: false,
		cancelEvents: false,
		enableRightButton: false,
		shape: null,
		preciseShape: null,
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
	width: float32;
	height: float32;
}

export function plainEvent(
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
