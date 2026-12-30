import { LineBox } from "../textLayout";
import { LabelText, TextRegime } from "./records";

when (voidSprites) {
	import { SpriteCell, spriteCell } from "../face";
	import { fontSpriteFace } from "../font/spriteFaces";
	import { snapBaseline } from "../glyphAtlas";
}

// The baseline a line draws from, in the label's units. On a cell grid the letters, the sprites and the
// lines under them share the cell's, a whole pixel below the snapped top of the line, as Ghostty's one
// cell_baseline (font/Metrics.zig:271-293 @96e0008d8); two baselines rounded apart leave a sprite a pixel
// off its row.
export function baselineOn(
	this entry: LabelText, line: LineBox, regime: TextRegime, fracY: float32, devicePerLocal: float32,
): float32 {
	when (voidSprites) {
		if (entry.options.forceWidth > 0.0 && regime == TextRegime.PixelExact && devicePerLocal > 0.0) {
			const face: int32 = fontSpriteFace(entry.style.font);
			if (face >= 0) {
				const cell: SpriteCell = spriteCell(face, entry.style.size * devicePerLocal);
				const room: float32 = entry.style.lineHeight > 0.0
					? line.height * devicePerLocal - (cell.height as float32)
					: 0.0;
				const top: int32 = snapBaseline(fracY + line.top * devicePerLocal + room * 0.5);
				return (((top + cell.topToBaseline) as float32) - fracY) / devicePerLocal;
			}
		}
	}
	return line.baseline;
}
