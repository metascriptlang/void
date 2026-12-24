import { Vec3, vec3, axisAngle } from "../math/math3d";
import { Camera3D, CameraView, ProjectionKind } from "../void3d/camera";
import {
	ClusterAssignment, ClusterConfig, ClusterError, ClusterLight, ClusterLightKind, assignLights,
} from "../void3d/clusters";
import {
	ClusterFrame, ClusterFrameError, assignFrame, clusterLightsOf, fillClusterLights, recordCountOf,
} from "../void3d/clusterFrame";
import { clusterIndexOf } from "../void3d/clusterLookup";
import { RecordTexture, fillRecordTexture, recordTexture } from "../void3d/clusterTextures";
import { DrawContext, DrawItem } from "../void3d/draw";
import {
	LIGHT_CLUSTER_FACTORS,
	LIGHT_CLUSTER_GRID,
	LIGHT_CLUSTER_SCREEN,
	LIGHT_CLUSTER_VIEW,
	LIGHT_COOKIE,
	LIGHT_CUBE_CASTERS,
	LIGHT_DIR_COUNT,
	LIGHT_FILL_COLORS,
	LIGHT_FILL_LIGHTS,
	LIGHT_RECORD_LENGTH,
	LIGHT_SPOT_CASTERS,
	LIGHT_UNIFORM_LENGTH,
	VERTEX_UNIFORM_LENGTH,
} from "../void3d/gpu3d";
import { Renderer, RendererError, beginFrame, setCameraView } from "../void3d/renderer";
import { PassList } from "../void3d/passList";
import { Phase } from "../void3d/material";
import {
	LightError, LightInstance, LightKind, Scene3D, Transform3D, addLightNode, collectLights,
} from "../void3d/scene";
import { vec2f, vec4f } from "../shader/std";
import { approx } from "./helpers";
when (voidDummy) {
	import { doorSetup, doorShutdown } from "../gpu/doorGpu.ms";
	import { DIR_SHADOW_UNIFORM_LENGTH, DirShadowMap } from "../void3d/dirShadowMap";
	import { RENDERER_UNIFORM_LENGTH, attachCubeShadow, attachSpotShadow } from "../void3d/renderer";

	test "the frame's light block names every directional light and shadow caster of the scene" {
		doorSetup(null, null, 2, 0, 1);
		defer doorShutdown();
		const context: DrawContext = DrawContext.withUniformCapacity(
			RENDERER_UNIFORM_LENGTH + 2 * DIR_SHADOW_UNIFORM_LENGTH,
		);
		const created: Result<Renderer, RendererError> = Renderer.create(context);
		const spots = DirShadowMap.createSpot(context, 64);
		const cubes = DirShadowMap.createCube(context, 64);
		if (!created.ok || !spots.ok || !cubes.ok) { unreachable; }
		const core: Renderer = created.value;
		attachSpotShadow(core, spots.value);
		attachCubeShadow(core, cubes.value);
		const view: CameraView = viewOf(false, 0.0);
		setCameraView(core, view);
		const scene: Scene3D = Scene3D.create(context);
		const spot: LightInstance = {
			...POINT, kind: LightKind.Spot, shape: { ...POINT.shape, angle: 0.8, falloff: 0.1 },
		};
		const near = Transform3D.fromTranslation(vec3(0.0, 1.0, 0.0));
		for (const light of [spot, POINT, spot, POINT]) {
			const _caster = addLightNode(scene, scene.rootId(), near, { ...light, shadows: true });
		}
		for (const power of [0.4, 0.3, 0.2] as float32[]) {
			const _sun = addLightNode(scene, scene.rootId(), Transform3D.identity(),
				{ ...POINT, kind: LightKind.Directional, power: power });
		}
		let lights: Vec<float32> = [];
		assert collectLights(scene, lights).ok;
		const items: Vec<DrawItem> = [];
		let camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		view.writeCameraBlock(camera);
		assert beginFrame(core, items, camera, lights).ok;
		const block: Vec<float32> = core.lightValues;
		assert block[LIGHT_DIR_COUNT] == 2.0;
		assert block[LIGHT_FILL_LIGHTS + 3] == lights[LIGHT_FILL_LIGHTS + 3] && block[LIGHT_FILL_LIGHTS + 3] > 0.0;
		assert block[LIGHT_FILL_COLORS + 4] == 1.0;
		assert block[LIGHT_SPOT_CASTERS] == 1.0 && block[LIGHT_SPOT_CASTERS + 1] == 3.0;
		assert block[LIGHT_CUBE_CASTERS] == 2.0 && block[LIGHT_CUBE_CASTERS + 1] == 4.0;
	}
}

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;

function viewOf(orthographic: boolean, x: float32): CameraView {
	const made: Camera3D = {
		position: vec3(x, 1.0, 4.0),
		yaw: 0.0,
		pitch: 0.0,
		projection: orthographic
			? { kind: ProjectionKind.Orthographic, worldPerTexel: 0.02, snap: false }
			: { kind: ProjectionKind.Perspective, fovY: 1.0 },
		nearPlane: 0.1,
		farPlane: 50.0,
	};
	const view = made.resolve(WIDTH, HEIGHT);
	if (!view.ok) { unreachable; }
	return view.value;
}

const POINT: LightInstance = {
	kind: LightKind.Point, color: vec3(1.0, 1.0, 1.0), radius: 3.0, power: 1.0, priority: 0,
};

function lightsOf(): Vec<float32> {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const _point = addLightNode(scene, scene.rootId(),
		Transform3D.fromTranslation(vec3(0.0, 0.0, -2.0)), POINT);
	const spot: LightInstance = {
		...POINT, kind: LightKind.Spot, radius: 5.0,
		shape: { ...POINT.shape, angle: 1.2, falloff: 0.2 },
	};
	const turned: Transform3D = {
		...Transform3D.fromTranslation(vec3(1.0, 0.0, -3.0)),
		rotation: axisAngle(vec3(0.0, 1.0, 0.0), -1.5707963268),
	};
	const _spot = addLightNode(scene, scene.rootId(), turned, spot);
	let lights: Vec<float32> = [];
	const collected: Result<int32, LightError> = collectLights(scene, lights);
	if (!collected.ok || collected.value != 2) { unreachable; }
	return move lights;
}

function near(a: Vec3, b: Vec3): boolean {
	return approx(a.x, b.x) && approx(a.y, b.y) && approx(a.z, b.z);
}

function headerOnly(): Vec<float32> {
	return new Array(LIGHT_UNIFORM_LENGTH);
}

test "the record count is what follows the header, and a torn record is refused" {
	const header: Vec<float32> = headerOnly();
	const none = recordCountOf(header);
	assert none.ok && none.value == 0;
	const two = recordCountOf(lightsOf());
	assert two.ok && two.value == 2;
	let torn: Vec<float32> = lightsOf();
	const _dropped = torn.pop();
	const refused = recordCountOf(torn);
	assert !refused.ok && refused.error == ClusterFrameError.RecordLength;
	const short: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH - 1);
	assert !recordCountOf(short).ok;
}

test "a spot record clusters by its cone and a point record by its range" {
	const lights: Vec<float32> = lightsOf();
	const made: Vec<ClusterLight> = clusterLightsOf(lights, 2);
	assert made[0].kind == ClusterLightKind.Point && approx(made[0].range, 3.0);
	assert near(made[0].position, vec3(0.0, 0.0, -2.0));
	assert made[1].kind == ClusterLightKind.Spot && approx(made[1].range, 5.0);
	assert near(made[1].position, vec3(1.0, 0.0, -3.0));
	assert near(made[1].direction, vec3(-1.0, 0.0, 0.0));
	assert approx(made[1].outerHalfAngle, 0.6);
}

function shapedLight(kind: LightKind): Vec<ClusterLight> {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	const light: LightInstance = {
		...POINT, kind: kind,
		shape: {
			...POINT.shape, angle: 1.0, verticalAngle: 1.0, falloff: 0.1,
			width: 6.0, height: 8.0, length: 4.0, capsuleRadius: 0.1,
		},
	};
	const _added = addLightNode(scene, scene.rootId(),
		Transform3D.fromTranslation(vec3(0.0, 0.0, -2.0)), light);
	let lights: Vec<float32> = [];
	const collected: Result<int32, LightError> = collectLights(scene, lights);
	if (!collected.ok || collected.value != 1) { unreachable; }
	return clusterLightsOf(lights, 1);
}

test "a capsule clusters by its range plus its half length, where its end lights" {
	const made: Vec<ClusterLight> = shapedLight(LightKind.Capsule);
	assert made[0].kind == ClusterLightKind.Point && approx(made[0].range, 5.0);
}

test "a rectangle clusters by its range plus the distance to its corner" {
	const made: Vec<ClusterLight> = shapedLight(LightKind.Rectangle);
	assert made[0].kind == ClusterLightKind.Point && approx(made[0].range, 8.0);
}

test "the record texture starts at the first record, past the header" {
	const lights: Vec<float32> = lightsOf();
	const texture: RecordTexture = recordTexture(lights, LIGHT_UNIFORM_LENGTH, [0, 1]);
	for (let i = 0; i < 2 * LIGHT_RECORD_LENGTH; i++) {
		assert texture.floats[i] == lights[LIGHT_UNIFORM_LENGTH + i];
	}
	assert texture.floats[2 * LIGHT_RECORD_LENGTH] == 0.0;
}

test "a frame with no record needs no view and lists one empty cluster" {
	const frame: ClusterFrame = ClusterFrame.create(ClusterConfig.defaults());
	let block: Vec<float32> = headerOnly();
	const assigned = assignFrame(frame, block, null, block);
	assert assigned.ok;
	if (!assigned.ok) { return; }
	assert assigned.value.counts.length == 1 && assigned.value.lightIndices.length == 0;
	assert block[LIGHT_CLUSTER_GRID] == 1.0 && block[LIGHT_CLUSTER_GRID + 3] == 1.0;
	assert block[LIGHT_CLUSTER_SCREEN + 2] == 0.0;
	const g: int32 = LIGHT_CLUSTER_GRID;
	const f: int32 = LIGHT_CLUSTER_FACTORS;
	assert clusterIndexOf(vec2f(5.0, 7.0), 0.0,
		vec4f(block[g], block[g + 1], block[g + 2], block[g + 3]),
		vec4f(block[f], block[f + 1], block[f + 2], block[f + 3])) == 0;
}

test "a frame with records and no view is refused" {
	const frame: ClusterFrame = ClusterFrame.create(ClusterConfig.defaults());
	let block: Vec<float32> = headerOnly();
	const refused = assignFrame(frame, lightsOf(), null, block);
	assert !refused.ok && refused.error == ClusterFrameError.NoView;
}

test "the block carries the view's depth plane, its screen and its projection kind" {
	for (const orthographic of [false, true]) {
		const frame: ClusterFrame = ClusterFrame.create(ClusterConfig.defaults());
		const view: CameraView = viewOf(orthographic, 0.5);
		let block: Vec<float32> = headerOnly();
		const assigned: Result<ClusterAssignment, ClusterFrameError> =
			assignFrame(frame, lightsOf(), view, block);
		assert assigned.ok;
		assert block[LIGHT_CLUSTER_GRID + 3] == (orthographic ? 1.0 : 0.0);
		const forward: Vec3 = view.basis.forward;
		assert near(vec3(block[LIGHT_CLUSTER_VIEW], block[LIGHT_CLUSTER_VIEW + 1],
			block[LIGHT_CLUSTER_VIEW + 2]), forward);
		assert approx(block[LIGHT_CLUSTER_VIEW + 3], -forward.dot(view.eye));
		assert block[LIGHT_CLUSTER_SCREEN + 1] == HEIGHT as float32;
		assert block[LIGHT_CLUSTER_SCREEN + 2] == 2.0;
	}
}

function beganWith(view: CameraView | null, drawn: CameraView): RendererError | null {
	const created: Result<Renderer, RendererError> =
		Renderer.create(DrawContext.withUniformCapacity(1024));
	if (!created.ok) { unreachable; }
	const core: Renderer = created.value;
	if (view !== null) { setCameraView(core, view); }
	let items: Vec<DrawItem> = [];
	let camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	drawn.writeCameraBlock(camera);
	const began: Result<boolean, RendererError> = beginFrame(core, items, camera, lightsOf());
	return began.ok ? null : began.error;
}

test "a lit frame is refused with no camera view, or one that is not the camera drawn" {
	const drawn: CameraView = viewOf(false, 0.0);
	assert beganWith(null, drawn) == RendererError.ClusterViewUnset;
	assert beganWith(viewOf(false, 0.5), drawn) == RendererError.ClusterViewStale;
}

test "a refused frame leaves the pass lists as the last frame left them" {
	const created: Result<Renderer, RendererError> =
		Renderer.create(DrawContext.withUniformCapacity(1024));
	if (!created.ok) { unreachable; }
	const core: Renderer = created.value;
	setCameraView(core, viewOf(false, 0.5));
	core.opaque = {
		...PassList.forPhase(Phase.Opaque),
		indices: [4, 7], depths: [0.0, 0.0], layers: [0, 1], orders: [0, 2], count: 2,
	};
	core.culledCount = 5;
	let items: Vec<DrawItem> = [];
	let camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	viewOf(false, 0.0).writeCameraBlock(camera);
	const began: Result<boolean, RendererError> = beginFrame(core, items, camera, lightsOf());
	assert !began.ok && began.error == RendererError.ClusterViewStale;
	assert core.opaque.count == 2 && core.opaque.indices[1] == 7 && core.culledCount == 5;
}

function sameInts(a: Readonly<Span<int32>>, b: Readonly<Span<int32>>): boolean {
	if (a.length != b.length) { return false; }
	for (let i = 0; i < a.length; i++) {
		if (a[i] != b[i]) { return false; }
	}
	return true;
}

test "refilled cluster lights keep their storage and drop the records that went away" {
	const lights: Vec<float32> = lightsOf();
	let kept: Vec<ClusterLight> = [];
	fillClusterLights(kept, lights, 2);
	fillClusterLights(kept, lights, 1);
	assert kept.length == 1 && approx(kept[0].range, 3.0);
	fillClusterLights(kept, lights, 2);
	const fresh: Vec<ClusterLight> = clusterLightsOf(lights, 2);
	assert kept.length == 2 && kept[1].kind == fresh[1].kind && approx(kept[1].range, 5.0);
	assert near(kept[1].direction, fresh[1].direction);
}

test "a frame after the depth range settled grows none of the frame's scratch" {
	const frame: ClusterFrame = ClusterFrame.create(ClusterConfig.defaults());
	const view: CameraView = viewOf(false, 0.5);
	let block: Vec<float32> = headerOnly();
	assert assignFrame(frame, lightsOf(), view, block).ok;
	const first = assignFrame(frame, lightsOf(), view, block);
	assert first.ok;
	const clusters: int32 = frame.scratch.known.length as int32;
	const pairs: int32 = frame.scratch.pairClusters.length as int32;
	const second = assignFrame(frame, lightsOf(), view, block);
	assert second.ok;
	if (!first.ok || !second.ok) { return; }
	assert frame.scratch.known.length == clusters && frame.scratch.pairClusters.length == pairs;
	assert frame.clusterLights.length == 2;
	assert sameInts(first.value.lightIndices, second.value.lightIndices);
	assert sameInts(first.value.offsets, second.value.offsets);
}

let seed: uint32 = 0x2545f491;

function nextUnit(): float32 {
	seed = seed ^ (seed << 13);
	seed = seed ^ (seed >> 17);
	seed = seed ^ (seed << 5);
	return ((seed >> 8) as float32) / 16777216.0;
}

const SCATTERED: int32 = 400;

function scatteredLights(): Vec<float32> {
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	for (let i = 0; i < SCATTERED; i++) {
		const at: Vec3 = vec3(nextUnit() * 80.0 - 40.0, nextUnit() * 20.0 - 10.0, nextUnit() * 80.0 - 60.0);
		const light: LightInstance = i % 7 == 3
			? { ...POINT, kind: LightKind.Spot, radius: 2.0 + nextUnit() * 4.0,
				shape: { ...POINT.shape, angle: 0.8, falloff: 0.1 } }
			: { ...POINT, radius: 1.0 + nextUnit() * 3.0 };
		const _added = addLightNode(scene, scene.rootId(), Transform3D.fromTranslation(at), light);
	}
	let lights: Vec<float32> = [];
	const collected: Result<int32, LightError> = collectLights(scene, lights);
	if (!collected.ok || collected.value != SCATTERED) { unreachable; }
	return move lights;
}

function recordAt(lights: Readonly<Span<float32>>, record: int32, k: int32): float32 {
	return lights[LIGHT_UNIFORM_LENGTH + record * LIGHT_RECORD_LENGTH + k];
}

test "the records kept are the ones the clusters list, each cluster listing the same lights" {
	const lights: Vec<float32> = scatteredLights();
	const view: CameraView = viewOf(false, 0.5);
	const config: ClusterConfig = ClusterConfig.defaults();
	const oracle: Result<ClusterAssignment, ClusterError> =
		assignLights(config, view, view.texelWidth, view.texelHeight, null,
			clusterLightsOf(lights, SCATTERED));
	assert oracle.ok;
	if (!oracle.ok) { return; }
	const frame: ClusterFrame = ClusterFrame.create(config);
	let block: Vec<float32> = headerOnly();
	const listed: int32 = oracle.value.lightIndices[0];
	let unlisted: int32 = -1;
	for (let i = 0; i < SCATTERED && unlisted < 0; i++) {
		let found: boolean = false;
		for (const index of oracle.value.lightIndices) { if (index == i) { found = true; } }
		if (!found) { unlisted = i; }
	}
	assert unlisted >= 0;
	block[LIGHT_SPOT_CASTERS] = (listed + 1) as float32;
	block[LIGHT_CUBE_CASTERS] = (unlisted + 1) as float32;
	block[LIGHT_COOKIE] = (listed + 1) as float32;
	const assigned = assignFrame(frame, lights, view, block);
	assert assigned.ok;
	if (!assigned.ok) { return; }
	const got: ClusterAssignment = assigned.value;
	assert sameInts(got.offsets, oracle.value.offsets) && sameInts(got.counts, oracle.value.counts);
	assert sameInts(got.pointCounts, oracle.value.pointCounts);
	assert got.lightIndices.length == oracle.value.lightIndices.length;
	let staged: RecordTexture = { width: 256, height: 0, floats: [] };
	fillRecordTexture(staged, lights, LIGHT_UNIFORM_LENGTH, frame.keptRecords);
	for (let i = 0; i < got.lightIndices.length; i++) {
		const kept: int32 = got.lightIndices[i];
		const was: int32 = oracle.value.lightIndices[i];
		for (let k = 0; k < LIGHT_RECORD_LENGTH; k++) {
			assert staged.floats[kept * LIGHT_RECORD_LENGTH + k] == recordAt(lights, was, k);
		}
	}
	assert frame.keptRecords.length < SCATTERED && frame.keptRecords.length > 0;
	assert block[LIGHT_CLUSTER_SCREEN + 2] == (frame.keptRecords.length as float32);
	assert block[LIGHT_SPOT_CASTERS] == (got.lightIndices[0] + 1) as float32;
	assert block[LIGHT_COOKIE] == block[LIGHT_SPOT_CASTERS];
	assert block[LIGHT_CUBE_CASTERS] == 0.0;
}
