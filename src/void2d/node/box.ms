import { Color, rgba } from "../types";
import {
	BoxStyle,
	NO_BOX_STYLE,
	allocateBoxStyle,
	checkFill,
	updateBoxStyle,
	releaseBoxStyle,
} from "../boxStyle";
import { DrawKind, Changed } from "./records";
import { NO_PAYLOAD, Scene2D } from "./store";
import { NodeRef, refOf, liveRow, markChanged } from "./nodeRef";
import { sized } from "./rows";
import { putPaint } from "./paint";
import { stop } from "../stop";

export function rect(this s: Scene2D, w: float32, h: float32, color: Color): NodeRef {
	const i: int32 = s.sized(DrawKind.Rect, NO_BOX_STYLE, w, h);
	s.paints[i] = { ...s.paints[i], color: color };
	return s.refOf(i);
}

export function setBoxStyle(this n: NodeRef, style: BoxStyle): NodeRef {
	const i: int32 = n.liveRow("setBoxStyle");
	checkFill(style.fill);
	n.takePaintable(i, "setBoxStyle");
	const s: Scene2D = n.scene;
	if (s.payloads[i] == NO_BOX_STYLE) {
		s.payloads[i] = allocateBoxStyle(style);
	} else {
		updateBoxStyle(s.payloads[i], style);
	}
	s.markChanged(i, Changed.Content);
	return n;
}

function stopOnUnpaintable(call: string, actual: DrawKind): void {
	stop(`${call} asked of a ${actual.toString()} node; ` +
		"only a Group or a Rect can take a background");
}

function takePaintable(this n: NodeRef, i: int32, call: string): void {
	const actual: DrawKind = n.scene.kinds[i];
	if (actual === DrawKind.Rect) { return; }
	if (actual !== DrawKind.Group) { stopOnUnpaintable(call, actual); }
	n.scene.kinds[i] = DrawKind.Rect;
	n.scene.putPaint(i, { ...n.scene.paints[i], color: rgba(0.0, 0.0, 0.0, 0.0) });
	n.scene.markChanged(i, Changed.Content);
}

export function setBackground(this n: NodeRef, c: Color): NodeRef {
	const i: int32 = n.liveRow("setBackground");
	n.takePaintable(i, "setBackground");
	n.scene.putPaint(i, { ...n.scene.paints[i], color: c });
	return n;
}

export function clearBackground(this n: NodeRef): NodeRef {
	const i: int32 = n.liveRow("clearBackground");
	const s: Scene2D = n.scene;
	const actual: DrawKind = s.kinds[i];
	if (actual !== DrawKind.Rect && actual !== DrawKind.Group) {
		stopOnUnpaintable("clearBackground", actual);
	}
	if (actual === DrawKind.Rect) {
		const payload: int32 = s.payloads[i];
		if (payload != NO_BOX_STYLE) {
			releaseBoxStyle(payload);
			s.payloads[i] = NO_PAYLOAD;
		}
		s.kinds[i] = DrawKind.Group;
		s.putPaint(i, { ...s.paints[i], color: rgba(0.0, 0.0, 0.0, 0.0) });
	}
	s.markChanged(i, Changed.Content);
	return n;
}
