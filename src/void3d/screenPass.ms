// The pass that draws one screen material (screenFx.ms) over a whole target.

import { Vec4 } from "../math/math3d";
import { endPass } from "../gpu/door";
import { ColorAttachment, TargetLayout, NO_DEPTH, beginPass } from "../gpu/target";
import { MaterialId } from "./draw";
import { Renderer, RendererError, drawScreen } from "./renderer";

export const NO_CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 0.0 };

export function drawScreenPass(
	core: Renderer,
	material: MaterialId,
	colors: Readonly<Span<ColorAttachment>>,
	layout: TargetLayout,
): void {
	beginPass(colors, NO_DEPTH);
	const drawn: Result<int32, RendererError> = drawScreen(core, material, layout);
	if (!drawn.ok) { stopOnRefusedPass(drawn.error); }
	endPass();
}

function stopOnRefusedPass(error: RendererError): void {
	console.log(`void3d: a screen pass was refused its material or mesh: ${error.toString()}`);
	unreachable;
}
