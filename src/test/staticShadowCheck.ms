// Static and mixed shadows: which casters each pass draws, when the cached map is drawn again and
// which of its layers, and the sun's cached light box.

import { Vec3, vec3, identity } from "../math/math3d";
import { RenderState } from "../gpu/state";
import {
	DrawContext, DrawItem, MeshId, addMaterial, reserveUniforms,
} from "../void3d/draw";
import { Material, Phase, ShadowCasting, UniformBlock } from "../void3d/material";
import { UniformError } from "../void3d/uniformPool";
import { Program, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH } from "../void3d/gpu3d";
import { RENDERER_UNIFORM_LENGTH } from "../void3d/renderer";
import {
	DirShadowMap, ShadowError, ShadowMode, DIR_SHADOW_UNIFORM_LENGTH, frameCasters,
	shadowBounds, staticShadowBounds,
} from "../void3d/dirShadowMap";
import { PassList, CasterSet, collectCasters } from "../void3d/passList";
import { Bounds3D } from "../void3d/bounds";
import { CameraBasis, Camera3D, CameraView, CameraError, ProjectionKind } from "../void3d/camera";
import { added, litShape } from "./drawHelpers";
when (voidDummy) {
	import { commit } from "../gpu/door";
	import { DOOR_STAT_PASSES, doorFrameStat, doorSetup, doorShutdown } from "../gpu/doorGpu.ms";
	import { identityQuat } from "../math/math3d";
	import { VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH } from "../void3d/gpu3d";
	import { castsAll, drawShadows } from "../void3d/dirShadowMap";
	import {
		LightKind, NodeId3D, Scene3D, Transform3D, addLightNode, collectLights, setLocal, setLightShadows,
	} from "../void3d/scene";


	function lampAt(scene: Scene3D, kind: LightKind, x: float32): NodeId3D {
		return addLightNode(scene, scene.rootId(), Transform3D.fromTranslation(vec3(x, 4.0, 0.0)), {
			kind, color: vec3(1.0, 1.0, 1.0), radius: 8.0, power: 1.0, priority: 0, shadows: true,
			shape: {
				angle: 1.0, verticalAngle: 1.0, falloff: 0.0, width: 1.0, height: 1.0, length: 1.0, capsuleRadius: 0.2,
			},
		});
	}

	// The passes one frame's shadows took.
	function passesOf(map: DirShadowMap, scene: Scene3D, items: Vec<DrawItem>): int64 {
		let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
		if (!collectLights(scene, lights).ok || !map.castsAll(items).ok) { unreachable; }
		const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		const _drawn: int32 = drawShadows(map, items, camera, lights);
		commit();
		return doorFrameStat(DOOR_STAT_PASSES);
	}

	test "a cached spot or cube map draws a light's layers again only when that light moves" {
		for (const kind of [LightKind.Spot, LightKind.Point]) {
			doorSetup(null, null, 2, 0, 1);
			defer doorShutdown();
			const context: DrawContext = castingContext();
			const made: Result<DirShadowMap, ShadowError> = kind == LightKind.Spot
				? DirShadowMap.createSpot(context, 64) : DirShadowMap.createCube(context, 64);
			if (!made.ok) { unreachable; }
			const map: DirShadowMap = made.value;
			const each: int64 = kind == LightKind.Spot ? 1 : 6;
			const items: Vec<DrawItem> = [itemOf(context, 0), itemOf(context, 1)];
			const scene: Scene3D = Scene3D.create(context);
			const first: NodeId3D = lampAt(scene, kind, 0.0);
			const second: NodeId3D = lampAt(scene, kind, 1.0);
			assert passesOf(map, scene, items) == 2 * each;
			assert passesOf(map, scene, items) == 2 * each;
			map.setShadowMode(ShadowMode.Static);
			assert passesOf(map, scene, items) == 2 * each;
			assert passesOf(map, scene, items) == 0;
			setLocal(scene, second, Transform3D.fromTranslation(vec3(2.0, 4.0, 0.0)));
			assert passesOf(map, scene, items) == each;
			assert passesOf(map, scene, items) == 0;
			const third: NodeId3D = lampAt(scene, kind, 3.0);
			assert passesOf(map, scene, items) == 3 * each;
			assert passesOf(map, scene, items) == 0;
			map.invalidateStatic();
			assert passesOf(map, scene, items) == 3 * each;
			map.setShadowMode(ShadowMode.Mixed);
			assert passesOf(map, scene, items) == 6 * each;
			assert passesOf(map, scene, items) == 3 * each;
			for (const lamp of [first, second, third]) { setLightShadows(scene, lamp, false); }
			map.setShadowMode(ShadowMode.Static);
			assert passesOf(map, scene, items) == each;
			setLightShadows(scene, first, true);
			assert passesOf(map, scene, items) == each;
			assert passesOf(map, scene, items) == 0;
			setLightShadows(scene, first, false);
			assert passesOf(map, scene, items) == 0;
		}
	}
}

// Materials 0 static, 1 dynamic, 2 static but not casting.
function castingContext(): DrawContext {
	const context: DrawContext = DrawContext.withUniformCapacity(
		RENDERER_UNIFORM_LENGTH + DIR_SHADOW_UNIFORM_LENGTH + 3 * MATERIAL_UNIFORM_LENGTH,
	);
	const _mesh: MeshId = added(context, litShape());
	const kinds: Vec<Material> = [
		Material.plain(Program.Lit, RenderState.defaults(), Phase.Opaque)
			.withShadows(ShadowCasting.On, false).withStaticShadows(true),
		Material.plain(Program.Lit, RenderState.defaults(), Phase.Opaque)
			.withShadows(ShadowCasting.On, false),
		Material.plain(Program.Lit, RenderState.defaults(), Phase.Opaque)
			.withShadows(ShadowCasting.Off, false).withStaticShadows(true),
	];
	for (const kind of kinds) {
		const block: Result<UniformBlock, UniformError> =
			reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
		if (!block.ok) { unreachable; }
		const made = addMaterial(context, { ...kind, uniforms: block.value });
		if (!made.ok) { unreachable; }
	}
	return context;
}

function itemOf(context: DrawContext, material: int32): DrawItem {
	return {
		mesh: { store: context.serial, index: 0, generation: 1 },
		material: { store: context.serial, index: material, generation: 1 },
		world: identity(),
	};
}

function collected(context: DrawContext, items: Vec<DrawItem>, set: CasterSet): Vec<int32> {
	let list: PassList = PassList.forPhase(Phase.Opaque);
	collectCasters(list, items, context.materials, set);
	let indices: Vec<int32> = [];
	for (let i = 0; i < list.count; i++) { indices.push(list.indices[i]); }
	return indices;
}

function same(a: Vec<int32>, b: Vec<int32>): boolean {
	if (a.length != b.length) { return false; }
	for (let i = 0; i < (a.length as int32); i++) {
		if (a[i] != b[i]) { return false; }
	}
	return true;
}

test "a material is dynamic until it opts into static shadows" {
	const plain: Material = Material.plain(Program.Lit, RenderState.defaults(), Phase.Opaque);
	assert !plain.staticShadows && plain.withStaticShadows(true).staticShadows;
	assert !plain.withStaticShadows(true).withStaticShadows(false).staticShadows;
}

test "the cached pass takes static casters, the per-frame pass of a mixed map the others" {
	const context: DrawContext = castingContext();
	const items: Vec<DrawItem> = [
		itemOf(context, 0), itemOf(context, 1), itemOf(context, 2), itemOf(context, 0),
		{ ...itemOf(context, 1), notShadowCaster: true },
	];
	assert same(collected(context, items, CasterSet.All), [0, 1, 3]);
	assert same(collected(context, items, CasterSet.StaticOnly), [0, 3]);
	assert same(collected(context, items, CasterSet.DynamicOnly), [1]);
}

test "dynamic draws every caster, mixed the dynamic ones, static none per frame" {
	assert frameCasters(ShadowMode.Dynamic) == CasterSet.All;
	assert frameCasters(ShadowMode.Mixed) == CasterSet.DynamicOnly;
	assert frameCasters(ShadowMode.Static) === null;
}

test "a cached mode draws its map until it is current; a dynamic map caches nothing" {
	const context: DrawContext = DrawContext.withUniformCapacity(DIR_SHADOW_UNIFORM_LENGTH);
	const made: Result<DirShadowMap, ShadowError> = DirShadowMap.create(context, 64);
	if (!made.ok) { unreachable; }
	const map: DirShadowMap = made.value;
	assert map.mode == ShadowMode.Dynamic && !map.redrawsStatic();
	for (const mode of [ShadowMode.Static, ShadowMode.Mixed]) {
		map.setShadowMode(mode);
		assert map.mode == mode && map.redrawsStatic() && !map.staticCurrent;
	}
	map.staticCurrent = true;
	map.invalidateStatic();
	assert !map.staticCurrent;
	map.setShadowMode(ShadowMode.Dynamic);
	assert !map.redrawsStatic() && map.staticRedraws == 0;
}

// Light space under DOWN: x is world x, y is world -z, z is world -y.
const DOWN: CameraBasis = {
	right: vec3(1.0, 0.0, 0.0),
	up: vec3(0.0, 0.0, -1.0),
	forward: vec3(0.0, -1.0, 0.0),
};

const AHEAD: CameraBasis = {
	right: vec3(1.0, 0.0, 0.0),
	up: vec3(0.0, 1.0, 0.0),
	forward: vec3(0.0, 0.0, -1.0),
};

function viewOf(eye: Vec3): CameraView {
	const camera: Camera3D = {
		position: eye, yaw: 0.0, pitch: 0.0, orientation: AHEAD,
		nearPlane: 1.0, farPlane: 20.0,
		projection: { kind: ProjectionKind.Perspective, fovY: (2.0 * Math.atan(0.5)) as float32 },
	};
	const view: Result<CameraView, CameraError> = camera.resolve(200, 100);
	if (!view.ok) { unreachable; }
	return view.value;
}

function near(a: float32, b: float32): boolean {
	return Math.abs(a - b) < 0.001;
}

test "the cached box fits every static caster, one the camera does not see included" {
	const outOfView: Bounds3D = Bounds3D.fromPoints(vec3(60.0, 0.0, -1.0), vec3(70.0, 1.0, 0.0));
	const kept: Bounds3D = staticShadowBounds(outOfView);
	assert near(kept.min.x, 65.0 - 5.0 * 1.01) && near(kept.max.x, 65.0 + 5.0 * 1.01);
	assert near(kept.min.y, 0.5 - 0.5 * 1.01) && near(kept.max.z, -0.5 + 0.5 * 1.01);
	const fitted: Bounds3D = shadowBounds(DOWN, outOfView, viewOf(vec3(0.0, 1.0, 0.0)).inverseViewProj);
	assert fitted.isEmpty();
	assert staticShadowBounds(Bounds3D.empty()).isEmpty();
}
