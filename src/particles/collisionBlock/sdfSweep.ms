import { Vec3f, abs, dot, length, max, vec3f } from "../../shader/std";
import { SdfRows, sdfPoint } from "../fieldBlock";
import { scaled, unitOrZero } from "../shapeBlock";
import { SURFACE_SDF, SweepPath, Contact, noContact, differenceAxis } from "./contact";

// The march and the projection of CollisionSDF.cs:88-215 @09e812d, over distances in simulation
// units.
const SDF_MARCHES: int32 = 8;
const SDF_PROJECTIONS: int32 = 4;

// A march of 9 reads, then the normal's 6; or 1, then 4 rounds of a normal and the distance after
// it.
export const SDF_READS: int32 = 29;
const SDF_NEAR: float32 = 0.00001;

export struct SdfSweep {
	// Where the next read is: sdfPoint(at).
	at: Vec3f;
	// -1 a distance along the path, 0 to 5 the normal's reads, 6 nothing left to read.
	read: int32;
	point: Vec3f;
	fraction: float32;
	slope: Vec3f;
	distance: float32;
	rounds: int32;
	behind: boolean;
	hit: boolean;
}

export function sdfSweep(path: SweepPath): SdfSweep {
	return {
		at: path.start, read: -1, point: path.start, fraction: 0.0, slope: vec3f(0.0, 0.0, 0.0),
		distance: 0.0, rounds: 0, behind: false, hit: false,
	};
}

// The sweep after the texel at `at` read `texel`. `side` is ColliderTable.surfaceResponse.w.
// Outside the box the field says only how near the surface can be, so a march there never steps
// over it.
export function sdfRead(
	q: SdfSweep, texel: float32, f: SdfRows, side: float32, path: SweepPath,
): SdfSweep {
	const inBox: float32 = texel * f.center.w;
	const outside: float32 = sdfPoint(q.at, f).w;
	const field: float32 = side < 0.0 ? -(inBox + outside)
		: (outside > 0.0 ? max(outside, inBox - outside) : inBox);
	let n: SdfSweep = q;
	if (q.read >= 0) {
		n.slope = q.slope + scaled(differenceAxis(q.read), field);
		n.read = q.read + 1;
		if (n.read < 6) {
			n.at = q.point + scaled(differenceAxis(n.read), f.size.w);
			return n;
		}
		if (q.behind) {
			n.point = q.point - scaled(unitOrZero(n.slope), q.distance);
			n.at = n.point;
			n.rounds = q.rounds + 1;
			n.read = -1;
		}
		return n;
	}
	const s: float32 = field - path.radius;
	const near: float32 = SDF_NEAR * f.center.w;
	n.distance = s;
	if (q.behind) {
		if (abs(s) < near || q.rounds == SDF_PROJECTIONS) {
			n.read = 6;
			return n;
		}
	} else if (s >= near) {
		const reach: float32 = length(path.displacement);
		n.rounds = q.rounds + 1;
		n.fraction = reach > 0.0 ? q.fraction + s / reach : 2.0;
		if (n.fraction > 1.0 || q.rounds == SDF_MARCHES) {
			n.read = 6;
			return n;
		}
		n.point = path.start + scaled(path.displacement, n.fraction);
		n.at = n.point;
		return n;
	} else {
		n.hit = true;
		n.behind = q.rounds == 0 && s < 0.0;
		n.rounds = 0;
	}
	n.slope = vec3f(0.0, 0.0, 0.0);
	n.read = 0;
	n.at = n.point + scaled(differenceAxis(0), f.size.w);
	return n;
}

// The contact of a finished sweep.
export function sdfContact(q: SdfSweep, path: SweepPath): Contact {
	if (!q.hit) { return noContact(); }
	const normal: Vec3f = unitOrZero(q.slope);
	return {
		normal, fraction: q.fraction,
		offset: q.point - (path.start + scaled(path.displacement, q.fraction)),
		surface: SURFACE_SDF, meets: dot(path.displacement, normal) < 0.0,
	};
}
