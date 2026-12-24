import { Scene2D, DrawKind, Changed } from "../node";
import {
	advanceBlink, blinkDueSeconds, cursorShown, labelTexts, NO_LABEL_TEXT,
} from "../labelText";

export function tick(this s: Scene2D, dt: float32): void {
	s.requireOpen("tick");
	for (let i: int32 = 0; i < (s.kinds.length as int32); i++) {
		const payload: int32 = s.payloads[i];
		match (s.kinds[i]) {
			DrawKind.Anim => {
				const shown: int32 = s.anims[payload].frameIndex();
				s.advanceAnim(payload, dt);
				if (s.anims[payload].frameIndex() != shown) { s.markChanged(i, Changed.Content); }
			},
			DrawKind.Label => {
				if (payload != NO_LABEL_TEXT) {
					const shown: boolean = cursorShown(labelTexts[payload]);
					advanceBlink(payload, dt);
					if (cursorShown(labelTexts[payload]) != shown) {
						s.markChanged(i, Changed.Text);
					}
				}
			},
			DrawKind.Group | DrawKind.Rect | DrawKind.Sprite | DrawKind.Graphics => {},
			DrawKind.Mask | DrawKind.ScaleGrid | DrawKind.TileGroup | DrawKind.Icon => {},
			DrawKind.Underline | DrawKind.Selection => {},
		}
	}
}

// Seconds until tick next changes a pixel, the soonest caret flip or Anim frame; Infinity when
// none is due, so a host can sleep until then (Flutter blinks its caret on a timer, not frames).
export function nextChangeSeconds(this s: Scene2D): float32 {
	s.requireOpen("nextChangeSeconds");
	let soonest: float32 = Infinity as float32;
	for (let i: int32 = 0; i < (s.kinds.length as int32); i++) {
		const payload: int32 = s.payloads[i];
		let due: float32 = Infinity as float32;
		match (s.kinds[i]) {
			DrawKind.Anim => { due = s.anims[payload].animDueSeconds(); },
			DrawKind.Label => {
				if (payload != NO_LABEL_TEXT) { due = blinkDueSeconds(labelTexts[payload]); }
			},
			DrawKind.Group | DrawKind.Rect | DrawKind.Sprite | DrawKind.Graphics => {},
			DrawKind.Mask | DrawKind.ScaleGrid | DrawKind.TileGroup | DrawKind.Icon => {},
			DrawKind.Underline | DrawKind.Selection => {},
		}
		if (due < soonest) { soonest = due; }
	}
	return soonest;
}
