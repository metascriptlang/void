import { glyphBox } from "../glyphBoxes";

const INK_SLOTS: int32 = 2048;

struct InkSlot {
	used: boolean;
	face: int32;
	glyph: int32;
	sizePx: float32;
	left: int32;
	top: int32;
	right: int32;
	bottom: int32;
}

let inkSlots: Vec<InkSlot> = new Array(0);

function inkSlotOf(face: int32, glyph: int32, sizePx: float32): int32 {
	if (inkSlots.length == 0) {
		for (let i = 0; i < INK_SLOTS; i++) {
			inkSlots.push({
				used: false, face: 0, glyph: 0, sizePx: 0.0, left: 0, top: 0, right: 0, bottom: 0,
			});
		}
	}
	const sizeKey: int64 = (sizePx * 64.0) as int64;
	const mixed: int64 = ((face as int64) * 73856093) ^ ((glyph as int64) * 19349663) ^
		(sizeKey * 83492791);
	return ((mixed & 0x7FFFFFFF) % (INK_SLOTS as int64)) as int32;
}

export function glyphInkBox(
	face: int32,
	glyph: int32,
	sizePx: float32,
): [float32, float32, float32, float32] {
	const i: int32 = inkSlotOf(face, glyph, sizePx);
	if (!inkSlots[i].used || inkSlots[i].face != face || inkSlots[i].glyph != glyph ||
		inkSlots[i].sizePx != sizePx) {
		const box = glyphBox(face, glyph, sizePx, 0.0);
		inkSlots[i] = {
			used: true, face: face, glyph: glyph, sizePx: sizePx, left: box[0], top: box[1],
			right: box[2], bottom: box[3],
		};
	}
	return [
		inkSlots[i].left as float32,
		inkSlots[i].top as float32,
		inkSlots[i].right as float32,
		inkSlots[i].bottom as float32,
	];
}
