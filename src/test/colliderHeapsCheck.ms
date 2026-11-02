import {
	Mat4, Vec3, Vec4, identity, scaling, translation, vec3, vec4,
} from "../math/math3d";
import { Bounds3D } from "../void3d/bounds";
import { Frustum3D, FrustumContainment } from "../void3d/frustum";
import { OrientedBounds3D, OrientedBoundsError } from "../void3d/orientedBounds";
import {
	PlaneError, normalizePlane, planeFromNormalPoint, planeFromPoints, planeSide,
	transformPlane,
} from "../void3d/plane";
import { Ray } from "../void3d/ray";
import { Sphere3D } from "../void3d/sphere";

function near(a: float64, b: float64): boolean { return Math.abs(a - b) < 0.00001; }

function nearVec(a: Vec3, b: Vec3): boolean {
	return near(a.x, b.x) && near(a.y, b.y) && near(a.z, b.z);
}

function nearPlane(a: Vec4, b: Vec4): boolean {
	return near(a.x, b.x) && near(a.y, b.y) && near(a.z, b.z) && near(a.w, b.w);
}

// Rows (0, 2, 0), (-4, 0, 0), (0, 0, 6), translated to (1, 2, 3): world x in [-1, 3],
// y in [1, 3], z in [0, 6].
function placed(): Mat4 {
	return {
		m11: 0.0, m12: 2.0, m13: 0.0, m14: 0.0,
		m21: -4.0, m22: 0.0, m23: 0.0, m24: 0.0,
		m31: 0.0, m32: 0.0, m33: 6.0, m34: 0.0,
		m41: 1.0, m42: 2.0, m43: 3.0, m44: 1.0,
	};
}

function placedBox(): OrientedBounds3D {
	const made = OrientedBounds3D.fromMatrix(placed());
	if (!made.ok) { unreachable; }
	return made.value;
}

function pointBox(): OrientedBounds3D {
	return {
		center: vec3(0, 0, 0), halfSize: vec3(0, 0, 0),
		axisX: vec3(1, 0, 0), axisY: vec3(0, 1, 0), axisZ: vec3(0, 0, 1),
	};
}

function hit(b: OrientedBounds3D, origin: Vec3, direction: Vec3): float64 {
	const ray: Ray = { origin: origin, direction: direction };
	const distance = b.rayIntersection(ray);
	if (!distance.ok) { unreachable; }
	return distance.value;
}

function perspective(): Mat4 {
	return {
		m11: 1.0, m12: 0.0, m13: 0.0, m14: 0.0,
		m21: 0.0, m22: 1.0, m23: 0.0, m24: 0.0,
		m31: 0.0, m32: 0.0, m33: -1.125, m34: -1.0,
		m41: 0.0, m42: 0.0, m43: -1.125, m44: 0.0,
	};
}

test "an oriented box from a matrix takes half the row lengths and the unit rows" {
	const b = placedBox();
	assert nearVec(b.center, vec3(1, 2, 3));
	assert nearVec(b.halfSize, vec3(1, 2, 3));
	assert nearVec(b.axisX, vec3(0, 1, 0));
	assert nearVec(b.axisY, vec3(-1, 0, 0));
	assert nearVec(b.axisZ, vec3(0, 0, 1));
}

test "a mirroring matrix gives positive half sizes and a flipped axis" {
	const made = OrientedBounds3D.fromMatrix(scaling(-2, 2, 2));
	assert made.ok;
	assert nearVec(made.value.halfSize, vec3(1, 1, 1));
	assert nearVec(made.value.axisX, vec3(-1, 0, 0));
	const ray: Ray = { origin: vec3(0, 0.5, -5), direction: vec3(0, 0, 1) };
	const distance = made.value.rayIntersection(ray);
	assert distance.ok && near(distance.value, 4);
}

test "a matrix with a zero axis or a shear is refused" {
	const flat = OrientedBounds3D.fromMatrix(scaling(1, 0, 1));
	assert !flat.ok && flat.error == OrientedBoundsError.ZeroScale;
	const sheared: Mat4 = { ...identity(), m21: 1.0 };
	const skew = OrientedBounds3D.fromMatrix(sheared);
	assert !skew.ok && skew.error == OrientedBoundsError.NonOrthonormalAxes;
}

test "a ray enters the oriented box at the slab entry, from inside at 0" {
	const b = placedBox();
	assert near(hit(b, vec3(-5, 2, 3), vec3(1, 0, 0)), 4);
	assert near(hit(b, vec3(1, 2, 3), vec3(1, 0, 0)), 0);
	assert near(hit(b, vec3(-5, 2, 3), vec3(-1, 0, 0)), -1);
	assert near(hit(b, vec3(1, 2, -10), vec3(0, 0, 1)), 10);
}

test "a ray parallel to a face hits on the face and misses beyond it" {
	const b = placedBox();
	assert near(hit(b, vec3(-5, 3, 3), vec3(1, 0, 0)), 4);
	assert near(hit(b, vec3(-5, 4, 3), vec3(1, 0, 0)), -1);
}

test "a zero-size oriented box is a point a ray can hit" {
	const b = pointBox();
	assert near(hit(b, vec3(-2, 0, 0), vec3(1, 0, 0)), 2);
	assert near(hit(b, vec3(-2, 0.5, 0), vec3(1, 0, 0)), -1);
	const inside = b.contains(vec3(0, 0, 0));
	assert inside.ok && inside.value;
}

test "an oriented box contains its corners and nothing past them" {
	const b = placedBox();
	const corner = b.contains(vec3(3, 3, 6));
	assert corner.ok && corner.value;
	const past = b.contains(vec3(3.001, 2, 3));
	assert past.ok && !past.value;
}

test "the closest point of an oriented box clamps in its own axes" {
	const b = placedBox();
	const outside = b.closestPoint(vec3(10, 2, 3));
	assert outside.ok && nearVec(outside.value, vec3(3, 2, 3));
	const diagonal = b.closestPoint(vec3(10, 10, -10));
	assert diagonal.ok && nearVec(diagonal.value, vec3(3, 3, 0));
	const inside = b.closestPoint(vec3(0, 2, 1));
	assert inside.ok && nearVec(inside.value, vec3(0, 2, 1));
}

test "an oriented box is in a sphere when they overlap" {
	const b = placedBox();
	const overlap: Sphere3D = { center: vec3(5, 2, 3), radius: 2.5 };
	const touching: Sphere3D = { center: vec3(5, 2, 3), radius: 2.0 };
	const around: Sphere3D = { center: vec3(1, 2, 3), radius: 100.0 };
	const a = b.inSphere(overlap);
	const t = b.inSphere(touching);
	const c = b.inSphere(around);
	assert a.ok && a.value;
	assert t.ok && !t.value;
	assert c.ok && c.value;
}

test "the eight vertices follow the index bits" {
	const corners = placedBox().vertices();
	assert corners.length == 8;
	assert nearVec(corners[0], vec3(3, 1, 0));
	assert nearVec(corners[1], vec3(3, 3, 0));
	assert nearVec(corners[2], vec3(-1, 1, 0));
	assert nearVec(corners[7], vec3(-1, 3, 6));
}

test "an invalid oriented box is refused by every query" {
	const skewed: OrientedBounds3D = { ...pointBox(), axisY: vec3(1, 0, 0) };
	const ray: Ray = { origin: vec3(0, 0, 0), direction: vec3(1, 0, 0) };
	const r = skewed.rayIntersection(ray);
	assert !r.ok && r.error == OrientedBoundsError.NonOrthonormalAxes;
	const c = skewed.contains(vec3(0, 0, 0));
	assert !c.ok && c.error == OrientedBoundsError.NonOrthonormalAxes;
	const nan: float32 = NaN as float32;
	const p = pointBox().closestPoint(vec3(nan, 0, 0));
	assert !p.ok && p.error == OrientedBoundsError.NonFinite;
}

test "a plane from three points is unit, faces the winding and keeps its points on it" {
	const plane = planeFromPoints(vec3(0, 0, 1), vec3(1, 0, 1), vec3(0, 1, 1));
	assert plane.ok && nearPlane(plane.value, vec4(0, 0, 1, -1));
	const above = planeSide(plane.value, vec3(0, 0, 2));
	const below = planeSide(plane.value, vec3(0, 0, 0));
	const on = planeSide(plane.value, vec3(5, 5, 1));
	assert above.ok && above.value;
	assert below.ok && !below.value;
	assert on.ok && on.value;
}

test "collinear or coincident points make no plane" {
	const line = planeFromPoints(vec3(0, 0, 0), vec3(1, 1, 1), vec3(2, 2, 2));
	assert !line.ok && line.error == PlaneError.Degenerate;
	const same = planeFromPoints(vec3(1, 2, 3), vec3(1, 2, 3), vec3(4, 0, 0));
	assert !same.ok && same.error == PlaneError.Degenerate;
}

test "a plane from a normal and a point keeps the normal's length until normalized" {
	const plane = planeFromNormalPoint(vec3(0, 2, 0), vec3(5, 3, 1));
	assert plane.ok && nearPlane(plane.value, vec4(0, 2, 0, -6));
	const unit = normalizePlane(plane.value);
	assert unit.ok && nearPlane(unit.value, vec4(0, 1, 0, -3));
	const zero = planeFromNormalPoint(vec3(0, 0, 0), vec3(1, 1, 1));
	assert !zero.ok && zero.error == PlaneError.Degenerate;
	const flat = normalizePlane(vec4(0, 0, 0, 1));
	assert !flat.ok && flat.error == PlaneError.Degenerate;
	const nan: float32 = NaN as float32;
	const bad = normalizePlane(vec4(nan, 1, 0, 0));
	assert !bad.ok && bad.error == PlaneError.NonFinite;
}

test "a plane moves with the matrix through its inverse transpose" {
	const plane = vec4(0, 0, 1, -1);
	const moved = transformPlane(plane, translation(0, 0, 4));
	assert moved.ok && nearPlane(moved.value, vec4(0, 0, 1, -5));
	const stretched = transformPlane(plane, scaling(1, 1, 2));
	assert stretched.ok && nearPlane(stretched.value, vec4(0, 0, 0.5, -1));
	const singular = transformPlane(plane, scaling(1, 1, 0));
	assert !singular.ok && singular.error == PlaneError.Degenerate;
}

test "a box overlaps a sphere strictly, and an empty box overlaps none" {
	const box = Bounds3D.fromValues(0, 0, 0, 1, 1, 1);
	assert box.inSphere({ center: vec3(2, 0.5, 0.5), radius: 1.5 });
	assert !box.inSphere({ center: vec3(2, 0.5, 0.5), radius: 1.0 });
	assert box.inSphere({ center: vec3(0.5, 0.5, 0.5), radius: 0.1 });
	assert !Bounds3D.empty().inSphere({ center: vec3(0, 0, 0), radius: 1.0e21 });
}

test "a box scales about its centre, and an empty one stays empty" {
	const grown = Bounds3D.fromValues(0, 0, 0, 1, 2, 4).scaledAboutCenter(2);
	assert nearVec(grown.min, vec3(-0.5, -1, -2)) && nearVec(grown.max, vec3(1.5, 3, 6));
	const shadow = Bounds3D.fromValues(0, 0, 0, 100, 100, 100).scaledAboutCenter(1.01);
	assert nearVec(shadow.min, vec3(-0.5, -0.5, -0.5));
	assert nearVec(shadow.max, vec3(100.5, 100.5, 100.5));
	assert Bounds3D.empty().scaledAboutCenter(2).isEmpty();
	assert Bounds3D.fromValues(0, 0, 0, 1, 1, 1).scaledAboutCenter(-1).isEmpty();
}

test "volume and bounding sphere of a box, zero for an empty one" {
	assert near(Bounds3D.fromValues(5, 5, 5, 1, 2, 3).volume(), 6);
	assert Bounds3D.empty().volume() == 0;
	const sphere = Bounds3D.fromValues(0, 0, 0, 2, 2, 2).toSphere();
	assert nearVec(sphere.center, vec3(1, 1, 1)) && near(sphere.radius, Math.sqrt(12) * 0.5);
	assert Bounds3D.empty().toSphere().radius == 0;
}

test "a frustum carried by a matrix holds the carried points" {
	const moved = Frustum3D.fromMatrix(identity()).transformed(translation(10, 0, 0));
	assert moved.ok;
	assert moved.value.containsPoint(vec3(10, 0, 0.5));
	assert !moved.value.containsPoint(vec3(0, 0, 0.5));
	assert near(moved.value.left.x, 1) && near(moved.value.left.w, -9);
	const view = Frustum3D.fromMatrix(perspective());
	const turned = view.transformed(scaling(2, 2, 2));
	assert turned.ok;
	assert turned.value.containsPoint(vec3(0, 0, -10));
	assert !turned.value.containsPoint(vec3(0, 0, -1));
	assert view.containsPoint(vec3(0, 0, -5)) && !view.containsPoint(vec3(0, 0, -10));
}

test "a frustum through a singular matrix is refused" {
	const flat = Frustum3D.fromMatrix(identity()).transformed(scaling(1, 0, 1));
	assert !flat.ok && flat.error == PlaneError.Degenerate;
}

test "containment of a box sorts outside, crossing and inside" {
	const view = Frustum3D.fromMatrix(identity());
	const inside = Bounds3D.fromPoints(vec3(-0.5, -0.5, 0.2), vec3(0.5, 0.5, 0.8));
	const crossing = Bounds3D.fromPoints(vec3(0.5, -0.5, 0.2), vec3(1.5, 0.5, 0.8));
	const outside = Bounds3D.fromPoints(vec3(2, -0.5, 0.2), vec3(3, 0.5, 0.8));
	const behind = Bounds3D.fromPoints(vec3(-0.5, -0.5, -1), vec3(0.5, 0.5, -0.5));
	assert view.containment(inside, true) == FrustumContainment.Inside;
	assert view.containment(crossing, true) == FrustumContainment.Intersects;
	assert view.containment(outside, true) == FrustumContainment.Outside;
	assert view.containment(behind, true) == FrustumContainment.Outside;
	assert view.containment(behind, false) == FrustumContainment.Inside;
	assert view.containment(Bounds3D.empty(), true) == FrustumContainment.Outside;
}

test "a ray collides with the view volume from its origin onward" {
	const box = identity();
	const through: Ray = { origin: vec3(-5, 0, 0.5), direction: vec3(1, 0, 0) };
	const above: Ray = { origin: vec3(-5, 2, 0.5), direction: vec3(1, 0, 0) };
	const away: Ray = { origin: vec3(-5, 0, 0.5), direction: vec3(-1, 0, 0) };
	const inside: Ray = { origin: vec3(0, 0, 0.5), direction: vec3(0, 1, 0) };
	const onFace: Ray = { origin: vec3(-5, 1, 0.5), direction: vec3(1, 0, 0) };
	assert through.collideFrustum(box);
	assert !above.collideFrustum(box);
	assert !away.collideFrustum(box);
	assert inside.collideFrustum(box);
	assert onFace.collideFrustum(box);
}

test "a ray behind the eye collides only when it turns toward the view" {
	const view = perspective();
	const receding: Ray = { origin: vec3(0, 0, 5), direction: vec3(0, 0, 1) };
	const returning: Ray = { origin: vec3(0, 0, 5), direction: vec3(0, 0, -1) };
	assert !receding.collideFrustum(view);
	assert returning.collideFrustum(view);
}
