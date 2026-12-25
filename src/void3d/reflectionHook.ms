// What a forward frame asks of the reflections setSsr gave it (ssr.ms), so an app that asks for
// none carries none.
import { DepthAttachment } from "../gpu/target";
import { DrawItem } from "./draw";
import { ProgramError } from "./gpu3d";
import { Renderer } from "./renderer";
import { FrameColours } from "./screenEffect";
import { BufferId, ImageViewId } from "../gpu/handles";

export interface FrameReflections {
	// Before anything of the frame changes: why an item cannot be drawn into the mirrors, or null.
	refusal: (core: Renderer, items: Readonly<Span<DrawItem>>) => ProgramError | null;
	// Over what `frame` holds, from the depth `depth` attaches and `depthView` reads.
	draw: (
		core: Renderer,
		items: Readonly<Span<DrawItem>>,
		frame: FrameColours,
		depth: DepthAttachment,
		depthView: ImageViewId,
		triangle: BufferId,
	) => void;
	close: () => void;
}
