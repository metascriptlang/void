// One batch of collectVisibleCulled's walk, the unit cullFanOut hands each thread as Bevy's
// check_visibility_cpu_culling hands each batch of its par_iter_mut (84e2d2c
// bevy_camera/src/visibility/mod.rs:786). It reads only what the cull rows own: a row culled by
// its sphere and kept box is decided here, and a row that needs its item is listed for the
// caller, who holds the items.

import { Vec4 } from "../math/math3d";
import { Frustum3D, intersectsBounds } from "./frustum";
import { ItemCulls, sphereBehind, keptWorld, bySphere } from "./itemCull";

// The rows of [start, end), ascending: `i` kept, `-i - 1` to be culled by item i; `excluded`
// counts the rows refused here.
export struct VisibleRange {
	kept: Vec<int32>;
	excluded: int32;
}

function normalLength(plane: Vec4): float32 {
	return Math.sqrt(plane.x * plane.x + plane.y * plane.y + plane.z * plane.z) as float32;
}

// `trusted[m]` holds when mesh m's bounds are the ones its rows were built from (trusts), so
// culls.bounds[m] is that mesh's box; `shadowOnly[k]` when material k draws only into shadows.
export function cullRange(
	culls: Readonly<ItemCulls>,
	frustum: Frustum3D,
	trusted: Readonly<Vec<boolean>>,
	shadowOnly: Readonly<Vec<boolean>>,
	early: boolean,
	start: int32,
	end: int32,
): VisibleRange {
	const left: float32 = normalLength(frustum.left);
	const right: float32 = normalLength(frustum.right);
	const bottom: float32 = normalLength(frustum.bottom);
	const top: float32 = normalLength(frustum.top);
	const near: float32 = normalLength(frustum.nearPlane);
	const far: float32 = normalLength(frustum.farPlane);
	let range: VisibleRange = { kept: [], excluded: 0 };
	for (let i = start; i < end; i++) {
		const sphere: Vec4 = culls.spheres[i];
		const spherical: boolean = bySphere(sphere);
		const inside: boolean = !spherical || (!sphereBehind(frustum.left, left, sphere) &&
			!sphereBehind(frustum.right, right, sphere) &&
			!sphereBehind(frustum.bottom, bottom, sphere) &&
			!sphereBehind(frustum.top, top, sphere) &&
			!sphereBehind(frustum.nearPlane, near, sphere) &&
			!sphereBehind(frustum.farPlane, far, sphere));
		if (early && !inside) {
			range.excluded = range.excluded + 1;
			continue;
		}
		if (shadowOnly[culls.rows[i].material]) { continue; }
		const mesh: int32 = culls.rows[i].mesh;
		if (!spherical || !trusted[mesh]) {
			range.kept.push(-i - 1);
			continue;
		}
		if (inside && frustum.intersectsBounds(culls.bounds[mesh], culls.keptWorld(i))) {
			range.kept.push(i);
		} else {
			range.excluded = range.excluded + 1;
		}
	}
	return range;
}
