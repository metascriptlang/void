import { Vec3, vec3 } from "../math/math3d";
import { Camera3D, CameraView, ProjectionKind } from "../void3d/camera";
import { ClusterAssignment, ClusterConfig } from "../void3d/clusters";
import { ClusterFrame, assignFrame, recordCountOf } from "../void3d/clusterFrame";
import { RecordTexture, fillRecordTexture } from "../void3d/clusterTextures";
import { DrawContext } from "../void3d/draw";
import {
	LIGHT_CUBE_CASTERS, LIGHT_RECORD_LENGTH, LIGHT_SPOT_CASTERS, LIGHT_UNIFORM_LENGTH,
} from "../void3d/gpu3d";
import {
	LightError, LightInstance, LightKind, Scene3D, Transform3D, addLightNode, collectLights,
} from "../void3d/scene";

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const SCATTERED: int32 = 300;

function viewAt(): CameraView {
	const made: Camera3D = {
		position: vec3(0.0, 0.0, 0.0),
		yaw: 0.0,
		pitch: 0.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 1.0 },
		nearPlane: 0.1,
		farPlane: 50.0,
	};
	const view = made.resolve(WIDTH, HEIGHT);
	if (!view.ok) { unreachable; }
	return view.value;
}

const POINT: LightInstance = {
	kind: LightKind.Point, color: vec3(1.0, 1.0, 1.0), radius: 2.0, power: 1.0, priority: 0,
};

let seed: uint32 = 0x1f123bb5;

function nextUnit(): float32 {
	seed = seed ^ (seed << 13);
	seed = seed ^ (seed >> 17);
	seed = seed ^ (seed << 5);
	return ((seed >> 8) as float32) / 16777216.0;
}

function shaped(kind: LightKind): LightInstance {
	return {
		...POINT, kind: kind, radius: 2.0 + nextUnit() * 3.0,
		shape: {
			...POINT.shape, angle: 0.9, verticalAngle: 0.9, falloff: 0.1,
			width: 3.0, height: 2.0, length: 4.0, capsuleRadius: 0.2,
		},
	};
}

function add(scene: Scene3D, at: Vec3, light: LightInstance): void {
	const _added = addLightNode(scene, scene.rootId(), Transform3D.fromTranslation(at), light);
}

function seededScene(): Scene3D {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	for (let i = 0; i < SCATTERED; i++) {
		const at: Vec3 = vec3(nextUnit() * 120.0 - 60.0, nextUnit() * 60.0 - 30.0, nextUnit() * 120.0 - 100.0);
		const kind: LightKind = i % 11 == 3 ? LightKind.Spot : i % 11 == 6 ? LightKind.Capsule
			: i % 11 == 9 ? LightKind.Rectangle : LightKind.Point;
		add(scene, at, kind == LightKind.Point
			? { ...POINT, radius: 1.0 + nextUnit() * 3.0 } : shaped(kind));
	}
	add(scene, vec3(1.0, 0.0, -6.0), { ...POINT, shadows: true });
	add(scene, vec3(-80.0, 0.0, 30.0), { ...shaped(LightKind.Spot), shadows: true });
	return scene;
}

function sameFloats(a: Readonly<Span<float32>>, b: Readonly<Span<float32>>): boolean {
	if (a.length != b.length) { return false; }
	for (let i = 0; i < a.length; i++) {
		if (a[i] != b[i]) { return false; }
	}
	return true;
}

function sameInts(a: Readonly<Span<int32>>, b: Readonly<Span<int32>>): boolean {
	if (a.length != b.length) { return false; }
	for (let i = 0; i < a.length; i++) {
		if (a[i] != b[i]) { return false; }
	}
	return true;
}

struct Frame {
	block: Vec<float32>;
	records: Vec<float32>;
	assignment: ClusterAssignment;
	written: int32;
}

function frameOf(scene: Scene3D, view: CameraView | null, ref lights: Vec<float32>): Frame {
	const collected: Result<int32, LightError> = collectLights(scene, lights, view);
	if (!collected.ok) { unreachable; }
	const counted = recordCountOf(lights);
	if (!counted.ok || counted.value != collected.value) { unreachable; }
	const frame: ClusterFrame = ClusterFrame.create(ClusterConfig.defaults());
	let block: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	for (let i = 0; i < LIGHT_UNIFORM_LENGTH; i++) { block[i] = lights[i]; }
	const assigned = assignFrame(frame, lights, viewAt(), false, block);
	if (!assigned.ok) { unreachable; }
	let staged: RecordTexture = { width: 256, height: 0, floats: [] };
	fillRecordTexture(staged, lights, LIGHT_UNIFORM_LENGTH, frame.keptRecords);
	return {
		block: move block, records: move staged.floats, assignment: assigned.value,
		written: collected.value,
	};
}

test "a frame collects records for the lights its frustum meets and clusters them as all of them" {
	const scene: Scene3D = seededScene();
	const view: CameraView = viewAt();
	let all: Vec<float32> = [];
	let seen: Vec<float32> = [];
	const everything: Frame = frameOf(scene, null, all);
	const visible: Frame = frameOf(scene, view, seen);
	assert everything.written == SCATTERED + 2;
	assert visible.written > 0 && visible.written < everything.written;
	assert seen.length == LIGHT_UNIFORM_LENGTH + visible.written * LIGHT_RECORD_LENGTH;
	assert sameInts(visible.assignment.offsets, everything.assignment.offsets);
	assert sameInts(visible.assignment.counts, everything.assignment.counts);
	assert sameInts(visible.assignment.pointCounts, everything.assignment.pointCounts);
	assert sameInts(visible.assignment.lightIndices, everything.assignment.lightIndices);
	assert sameFloats(visible.records, everything.records);
	assert sameFloats(visible.block, everything.block);
}

test "a shadow caster the frustum rejects gets no record and no caster id, as the clusters left it" {
	const scene: Scene3D = seededScene();
	let all: Vec<float32> = [];
	let seen: Vec<float32> = [];
	const everything: Frame = frameOf(scene, null, all);
	const visible: Frame = frameOf(scene, viewAt(), seen);
	assert all[LIGHT_SPOT_CASTERS] != 0.0 && seen[LIGHT_SPOT_CASTERS] == 0.0;
	assert everything.block[LIGHT_SPOT_CASTERS] == 0.0 && visible.block[LIGHT_SPOT_CASTERS] == 0.0;
	assert seen[LIGHT_CUBE_CASTERS] != 0.0 && seen[LIGHT_CUBE_CASTERS] <= (visible.written as float32);
	assert visible.block[LIGHT_CUBE_CASTERS] == everything.block[LIGHT_CUBE_CASTERS];
	assert visible.block[LIGHT_CUBE_CASTERS] != 0.0;
}

test "a vector reused across frames of different counts holds exactly the frame's floats" {
	const scene: Scene3D = seededScene();
	let reused: Vec<float32> = [];
	const _all = frameOf(scene, null, reused);
	const _again = frameOf(scene, viewAt(), reused);
	let fresh: Vec<float32> = [];
	const _once = frameOf(scene, viewAt(), fresh);
	assert sameFloats(reused, fresh);
}

test "every float of a collected frame is a number, the slots a record leaves unset included" {
	const scene: Scene3D = seededScene();
	let seen: Vec<float32> = [];
	const _seen = frameOf(scene, viewAt(), seen);
	for (let i = 0; i < seen.length; i++) {
		const f: float32 = seen[i];
		assert Number.isFinite(f), `float ${i} is ${f}`;
	}
}
