import { Vec2f, Vec4f, dot, vec4f } from "../../shader/std";
import { roundedRectDistance, cornerRadius, coverageFromDistance } from "./shapes";

export function clipEdgeDistance(world: Vec2f, clipU: Vec4f, clipV: Vec4f): Vec4f {
	if (clipU.w > clipU.z) {
		const cu = dot(world, clipU.xy);
		const cv = dot(world, clipV.xy);
		return vec4f(cu - clipU.z, clipU.w - cu, cv - clipV.z, clipV.w - cv);
	}
	return vec4f(1.0);
}

// xy the point from the rounded clip's centre, zw its half extents, all in device pixels.
export function roundClipPoint(world: Vec2f, roundU: Vec4f, roundV: Vec4f, radii: Vec4f): Vec4f {
	if (dot(radii, vec4f(1.0)) <= 0.0) {
		return vec4f(0.0);
	}
	return vec4f(dot(world, roundU.xy) - roundU.z, dot(world, roundV.xy) - roundV.z, roundU.w,
		roundV.w);
}

export function roundClipCoverage(round: Vec4f, radii: Vec4f): float32 {
	if (dot(radii, vec4f(1.0)) <= 0.0) {
		return 1.0;
	}
	const distance = roundedRectDistance(round.xy, round.zw, cornerRadius(round.xy, radii));
	return coverageFromDistance(distance, 1.0);
}
