import { translation, vec3 } from "../math/math3d";
import { DrawContext } from "../void3d/draw";
import { Bounds3D, fromPoints } from "../void3d/bounds";
import { Graphics3D, GraphicsError } from "../void3d/graphics3d";
import { vertexCount } from "../void3d/meshData";
import {
	Scene3D,
	Transform3D,
	addGroup,
	rootId,
	setLocal,
} from "../void3d/scene";
import { SkinPalette, create } from "../void3d/skinPalette";
import { SkinPose, bind, syncSkinPose } from "../void3d/skinPose";
import {
	JointLinesError,
	jointLines,
	sphereColliderLines,
	wireBox,
	wireCapsule,
	wireSphere,
} from "../void3d/debugShapes";

const VERTEX_FLOATS: int32 = 12;
const SEGMENT_FLOATS: int32 = 4 * VERTEX_FLOATS;

function segmentCount(graphics: Graphics3D): int32 {
	return graphics.data.vertexCount() / 4;
}

// A screen line keeps its start in the position channels and its end minus
// start in the normal channels.
function segmentAt(graphics: Graphics3D, index: int32): Vec<float64> {
	const base: int32 = index * SEGMENT_FLOATS;
	let out: Vec<float64> = [];
	for (let axis = 0; axis < 3; axis++) {
		out.push(graphics.data.vertices[base + axis]);
	}
	for (let axis = 0; axis < 3; axis++) {
		out.push(
			(graphics.data.vertices[base + axis] as float64) +
				(graphics.data.vertices[base + 3 + axis] as float64),
		);
	}
	return move out;
}

function matches(
	graphics: Graphics3D,
	expected: Readonly<Span<float64>>,
): boolean {
	if (segmentCount(graphics) * 6 != expected.length) {
		return false;
	}
	for (let i = 0; i < segmentCount(graphics); i++) {
		const got = segmentAt(graphics, i);
		for (let k = 0; k < 6; k++) {
			if (Math.abs(got[k] - expected[i * 6 + k]) > 0.00001) {
				return false;
			}
		}
	}
	return true;
}

// Recorded from the reference shapes run with a stub that keeps each lineTo
// as [from, to].
const BOX_ORACLE: float64[] = [
	-1, -2, -3, 4, -2, -3,
	4, -2, -3, 4, 5, -3,
	4, 5, -3, -1, 5, -3,
	-1, 5, -3, -1, -2, -3,
	-1, -2, -3, -1, -2, 6,
	-1, -2, 6, 4, -2, 6,
	4, -2, 6, 4, 5, 6,
	4, 5, 6, -1, 5, 6,
	-1, 5, 6, -1, -2, 6,
	4, -2, -3, 4, -2, 6,
	-1, 5, -3, -1, 5, 6,
	4, 5, -3, 4, 5, 6,
];

const SPHERE_R2_N4_ORACLE: float64[] = [
	2, 0, 0, -1, 1.7320508, 0,
	-1, 1.7320508, 0, -1, -1.7320508, 0,
	-1, -1.7320508, 0, 2, 0, 0,
	0, 2, 0, 0, -1, 1.7320508,
	0, -1, 1.7320508, 0, -1, -1.7320508,
	0, -1, -1.7320508, 0, 2, 0,
	2, 0, 0, -1, 0, 1.7320508,
	-1, 0, 1.7320508, -1, 0, -1.7320508,
	-1, 0, -1.7320508, 2, 0, 0,
];

const CAPSULE_R1_L2_N5_ORACLE: float64[] = [
	-1, 1, 0, 1, 1, 0,
	-1, -1, 0, 1, -1, 0,
	-1, 0, 1, 1, 0, 1,
	-1, 0, -1, 1, 0, -1,
	1, 1, 0, 1, 0, 1,
	1, 0, 1, 1, -1, 0,
	1, -1, 0, 1, 0, -1,
	1, 0, -1, 1, 1, 0,
	-1, 1, 0, -1, 0, 1,
	-1, 0, 1, -1, -1, 0,
	-1, -1, 0, -1, 0, -1,
	-1, 0, -1, -1, 1, 0,
	0.29289322, -0.70710678, 0, 1, -1, 0,
	1, -1, 0, 1.70710678, -0.70710678, 0,
	1.70710678, -0.70710678, 0, 2, 0, 0,
	2, 0, 0, 1.70710678, 0.70710678, 0,
	-1, 1, 0, -1.70710678, 0.70710678, 0,
	-1.70710678, 0.70710678, 0, -2, 0, 0,
	-2, 0, 0, -1.70710678, -0.70710678, 0,
	-1.70710678, -0.70710678, 0, -1, -1, 0,
	0.29289322, 0, -0.70710678, 1, 0, -1,
	1, 0, -1, 1.70710678, 0, -0.70710678,
	1.70710678, 0, -0.70710678, 2, 0, 0,
	2, 0, 0, 1.70710678, 0, 0.70710678,
	-1, 0, 1, -1.70710678, 0, 0.70710678,
	-1.70710678, 0, 0.70710678, -2, 0, 0,
	-2, 0, 0, -1.70710678, 0, -0.70710678,
	-1.70710678, 0, -0.70710678, -1, 0, -1,
];

const CAPSULE_R05_L3_N4_CAPS_ORACLE: float64[] = [
	1.25, -0.4330127, 0, 1.75, -0.4330127, 0,
	1.75, -0.4330127, 0, 2, 0, 0,
	2, 0, 0, 1.75, 0.4330127, 0,
	-1.75, 0.4330127, 0, -2, 0, 0,
	-2, 0, 0, -1.75, -0.4330127, 0,
	-1.75, -0.4330127, 0, -1.25, -0.4330127, 0,
];

test "wire box draws the twelve reference edges in order, red, one wide" {
	let g = Graphics3D.create();
	assert wireBox(g, Bounds3D.fromPoints(vec3(-1, -2, -3), vec3(4, 5, 6))).ok;
	assert matches(g, BOX_ORACLE);
	assert g.width == 1;
	assert g.data.vertices[8] == 1 &&
		g.data.vertices[9] == 0 &&
		g.data.vertices[10] == 0;
}

test "wire sphere draws three circles, each closed on its first point" {
	let g = Graphics3D.create();
	assert wireSphere(g, vec3(0, 0, 0), 2, 0xff0000, 4).ok;
	assert matches(g, SPHERE_R2_N4_ORACLE);
	let full = Graphics3D.create();
	assert wireSphere(full, vec3(0, 0, 0), 1).ok;
	assert segmentCount(full) == 3 * 31;
}

test "sphere collider lines are the wire sphere at the collider centre" {
	let g = Graphics3D.create();
	assert sphereColliderLines(g, { center: vec3(5, 6, 7), radius: 2 }).ok;
	const first = segmentAt(g, 0);
	assert Math.abs(first[0] - 7) < 0.00001 && first[1] == 6 && first[2] == 7;
	assert segmentCount(g) == 3 * 31;
}

test "wire capsule draws side lines, end rings and uneven caps" {
	let g = Graphics3D.create();
	assert wireCapsule(g, 1, 2, 0xff0000, 5).ok;
	assert matches(g, CAPSULE_R1_L2_N5_ORACLE);
	let even = Graphics3D.create();
	assert wireCapsule(even, 0.5, 3, 0xff0000, 4).ok;
	assert segmentCount(even) == 22;
	for (let i = 0; i < 6; i++) {
		const got = segmentAt(even, 10 + i);
		for (let k = 0; k < 6; k++) {
			assert Math.abs(got[k] - CAPSULE_R05_L3_N4_CAPS_ORACLE[i * 6 + k]) <
				0.00001;
		}
	}
}

test "a shape with fewer than two segments is refused before drawing" {
	let g = Graphics3D.create();
	const sphere = wireSphere(g, vec3(0, 0, 0), 1, 0xff0000, 1);
	assert !sphere.ok;
	if (!sphere.ok) {
		assert sphere.error == GraphicsError.Shape;
	}
	assert !wireCapsule(g, 1, 2, 0xff0000, 0).ok;
	assert g.data.vertexCount() == 0;
}

test "joint lines start at the skin or nearest ancestor joint, follow pose" {
	const scene = Scene3D.create(DrawContext.withUniformCapacity(0));
	const actor = addGroup(scene, scene.rootId(), {
		...Transform3D.identity(),
		position: { x: 10.0, y: 0.0, z: 0.0 },
	});
	const hip = addGroup(scene, actor, {
		...Transform3D.identity(),
		position: { x: 2.0, y: 0.0, z: 0.0 },
	});
	const spacer = addGroup(scene, hip, Transform3D.identity());
	const knee = addGroup(scene, spacer, {
		...Transform3D.identity(),
		position: { x: 0.0, y: 3.0, z: 0.0 },
	});
	const palette = SkinPalette.create([0, 1]);
	assert palette.ok;
	if (!palette.ok) {
		return;
	}
	const pose = SkinPose.bind(
		scene,
		[0, 1],
		[hip, knee],
		[translation(-2.0, 0.0, 0.0), translation(-2.0, -3.0, 0.0)],
		[palette.value],
	);
	assert pose.ok;
	if (!pose.ok) {
		return;
	}
	let g = Graphics3D.create();
	const early = jointLines(g, pose.value, actor);
	assert !early.ok;
	if (!early.ok) {
		assert early.error == JointLinesError.PoseNotSynced;
	}
	assert pose.value.syncSkinPose().ok;
	assert jointLines(g, pose.value, actor).ok;
	assert matches(g, [10, 0, 0, 12, 0, 0, 12, 0, 0, 12, 3, 0]);
	assert g.data.vertices[8] == 0 &&
		g.data.vertices[9] == 0 &&
		g.data.vertices[10] == 1;
	const yellow: int32 = SEGMENT_FLOATS + 8;
	assert g.data.vertices[yellow] == 1 && g.data.vertices[yellow + 1] == 1;
	assert g.data.vertices[yellow + 2] == 0;
	setLocal(scene, actor, {
		...Transform3D.identity(),
		position: { x: 20.0, y: 0.0, z: 1.0 },
	});
	assert pose.value.syncSkinPose().ok;
	let moved = Graphics3D.create();
	assert jointLines(moved, pose.value, actor).ok;
	assert matches(moved, [20, 0, 1, 22, 0, 1, 22, 0, 1, 22, 3, 1]);
}
