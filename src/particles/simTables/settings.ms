import {
	ParticleSystemAsset, RenderAlignment, RenderMode, RendererModule, SimulationSpace,
	TextureSheetAnimationModule, TextureSheetAnimationType, TextureSheetRowMode,
} from "../asset";
import { SheetRows } from "../simBlocks";
import { vec4f } from "../../shader/std";

export function drawsVelocity(r: Borrow<RendererModule>): boolean {
	return r.renderMode == RenderMode.Stretch || r.alignment == RenderAlignment.Velocity;
}

export function sheetRows(sheet: Borrow<TextureSheetAnimationModule>): SheetRows {
	return {
		mode: vec4f(
			(sheet.timeMode as int32) as float32,
			sheet.cycleCount > 0 ? sheet.cycleCount as float32 : 1.0, sheet.fps,
			flag(sheet.animation == TextureSheetAnimationType.SingleRow),
		),
		tiles: vec4f(
			sheet.numTilesX as float32, sheet.numTilesY as float32,
			(sheet.rowMode == TextureSheetRowMode.Random ? -1 : sheet.rowIndex) as float32, 0.0,
		),
		speeds: vec4f(sheet.speedRange.min, sheet.speedRange.max, 0.0, 0.0),
	};
}

export function flag(on: boolean): float32 {
	return on ? 1.0 : 0.0;
}

export function crosses(a: Borrow<ParticleSystemAsset>, space: SimulationSpace): float32 {
	return flag(space != a.main.simulationSpace);
}
