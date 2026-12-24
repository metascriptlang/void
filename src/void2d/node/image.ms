import { Tile } from "../types";
import { ImageStyle, NO_IMAGE_STYLE, allocateImageStyle, updateImageStyle } from "../imageStyle";
import { DrawKind, Changed } from "./records";
import { Scene2D } from "./store";
import { NodeRef, refOf, liveRow, markChanged } from "./nodeRef";
import { sized } from "./rows";

export function sprite(this s: Scene2D, t: Tile): NodeRef {
	const i: int32 = s.sized(DrawKind.Sprite, NO_IMAGE_STYLE, t.w, t.h);
	s.contents[i] = { ...s.contents[i], tile: t };
	return s.refOf(i);
}

export function setImageStyle(this n: NodeRef, style: ImageStyle): NodeRef {
	const i: int32 = n.liveRow("setImageStyle");
	const s: Scene2D = n.scene;
	const kind: DrawKind = s.kinds[i];
	if (kind !== DrawKind.Sprite && kind !== DrawKind.Anim) {
		console.log(
			`void2d: setImageStyle asked of a ${kind.toString()} node; only a Sprite or an ` +
			"Anim has an image style",
		);
		unreachable;
	}
	const current: int32 = s.imageStyleOf(i);
	let next: int32 = current;
	if (current == NO_IMAGE_STYLE) {
		next = allocateImageStyle(style);
	} else {
		updateImageStyle(current, style);
	}
	if (kind === DrawKind.Anim) {
		s.anims[s.payloads[i]].imageStyle = next;
	} else {
		s.payloads[i] = next;
	}
	s.markChanged(i, Changed.Content);
	return n;
}

export function imageStyleOf(this s: Scene2D, i: int32): int32 {
	match (s.kinds[i]) {
		DrawKind.Sprite => { return s.payloads[i]; },
		DrawKind.Anim => { return s.anims[s.payloads[i]].imageStyle; },
		_ => { return NO_IMAGE_STYLE; },
	}
}
