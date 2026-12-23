import { Vec4f, vec2i, vec2u } from "../../shader/std";

export const SLOT_FLOATS: int32 = 32;
export const SLOT_VARYINGS: string =
	"hasMotion hasSpeed hasMoved hasSize hasStart hasTurn hasColor hasBirth";

// The same as vertex attributes, then as what the stage captures.
export struct SlotInput {
	hadMotion: Vec4f;
	hadSpeed: Vec4f;
	hadMoved: Vec4f;
	hadSize: Vec4f;
	hadStart: Vec4f;
	hadTurn: Vec4f;
	hadColor: Vec4f;
	hadBirth: Vec4f;
}

export function seedOf(start: Vec4f, turn: Vec4f): uint32 {
	const halves = vec2u(vec2i(start.w as int32, turn.w as int32));
	return halves.x | (halves.y << 16);
}
