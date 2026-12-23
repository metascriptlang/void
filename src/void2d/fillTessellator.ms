import { Vec2 } from "./types";
import { FillRule } from "./fillTessellator/rule";
import { EventQueue } from "./fillTessellator/eventQueue";
import { refuse, FillTessellation, FillTessellator } from "./fillTessellator/state";
import { run } from "./fillTessellator/sweep";

export { FillRule, DEFAULT_FILL_RULE } from "./fillTessellator/rule";
export { FillTessellation } from "./fillTessellator/state";

export function tessellateFill(
	points: Readonly<Span<Vec2>>,
	loopEnds: Readonly<Span<int32>>,
	rule: FillRule,
): FillTessellation {
	for (const p of points) {
		if (p.x != p.x || p.y != p.y) { refuse("got a NaN position"); }
	}
	const tess: FillTessellator = new FillTessellator(rule);
	const queue: EventQueue = tess.events;
	let start: int32 = 0;
	for (const end of loopEnds) {
		if (end > start) {
			queue.begin(points[start], start);
			for (let i: int32 = start + 1; i < end; i++) { queue.lineSegment(points[i], i); }
			queue.end(points[start], start);
		}
		start = end;
	}
	queue.sort();
	tess.run();
	return { positions: tess.positions, endpoints: tess.endpoints, triangles: tess.triangles };
}
