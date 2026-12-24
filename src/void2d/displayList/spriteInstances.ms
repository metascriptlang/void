import { Color } from "../types";
import { copyFloats } from "../wordCopy";
import { REC_SPRITE_FLOATS } from "../instanceLayout";
import { activeContext } from "./context";
import { growTo } from "./grow";

function spriteSlot(): int32 {
	if (!activeContext.limited ||
			activeContext.spriteInstanceTotal < activeContext.limit.spriteInstances) {
		return activeContext.spriteInstanceTotal;
	}
	const at: int32 = activeContext.spill.spriteInstances;
	activeContext.spill = { ...activeContext.spill, spriteInstances: at + 1 };
	return at;
}

// The sprite stream is separate rather than a wide record with unused lanes: guardrail 8
// says a sprite-only scene must not pay for the UI pipeline, and paying 31 words to record
// 16 is exactly that. It is also what makes B5 assertable - a sprite-only frame has
// uiInstanceCount() == 0, which no mode count could prove.
export function pushSpriteInstance(
	a: float32, b: float32, c: float32, d: float32,
	tx: float32, ty: float32, w: float32, h: float32,
	u0: float32, v0: float32, u1: float32, v1: float32,
	color: Color,
): void {
	const at: int32 = spriteSlot();
	growTo(activeContext.spriteInstances, (at + 1) * REC_SPRITE_FLOATS);
	putSpriteInstance(at, a, b, c, d, tx, ty, w, h, u0, v0, u1, v1, color);
	activeContext.spriteInstanceTotal = activeContext.spriteInstanceTotal + 1;
}

export function putSpriteInstance(
	index: int32,
	a: float32, b: float32, c: float32, d: float32,
	tx: float32, ty: float32, w: float32, h: float32,
	u0: float32, v0: float32, u1: float32, v1: float32,
	color: Color,
): void {
	const record: float32[REC_SPRITE_FLOATS] = [
		a, b, c, d, tx, ty, w, h, u0, v0, u1, v1, color.r, color.g, color.b, color.a,
	];
	copyFloats(
		activeContext.spriteInstances, index * REC_SPRITE_FLOATS, record, 0, REC_SPRITE_FLOATS,
	);
}
