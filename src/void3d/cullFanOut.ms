// The walk in one range where no thread pool runs (JS); cullFanOut.cms splits it.

import { Frustum3D } from "./frustum";
import { ItemCulls } from "./itemCull";
import { VisibleRange, cullRange } from "./visibleRange";

export function cullRanges(
	culls: Readonly<ItemCulls>,
	frustum: Frustum3D,
	trusted: Readonly<Vec<boolean>>,
	shadowOnly: Readonly<Vec<boolean>>,
	early: boolean,
): VisibleRange[] {
	return [cullRange(culls, frustum, trusted, shadowOnly, early, 0, culls.rows.length as int32)];
}
