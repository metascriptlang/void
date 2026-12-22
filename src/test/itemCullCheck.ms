import {
	Mat4, vec3, translation, rotationX, rotationY, rotationZ, quatOfRotation,
} from "../math/math3d";
import { Bounds3D } from "../void3d/bounds";
import { Frustum3D } from "../void3d/frustum";
import {
	DrawContext, DrawItem, GpuMesh, MeshId, addMaterial, reserveUniforms,
} from "../void3d/draw";
import { Material, Phase, ShadowCasting } from "../void3d/material";
import { RenderState } from "../gpu/state";
import {
	Program, ProgramKey, VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH, MATERIAL_UNIFORM_SLOT,
	MATERIAL_UNIFORM_LENGTH,
} from "../void3d/gpu3d";
import {
	Renderer, RENDERER_UNIFORM_LENGTH, beginFrame,
} from "../void3d/renderer";
import {
	Scene3D, NodeId3D, Transform3D, addMeshNode, refresh, setLocal, setMeshRange, setMaterialOf,
} from "../void3d/scene";
import { PassList, collectVisible, collectVisibleCulled } from "../void3d/passList";
import { cullRanges } from "../void3d/cullFanOut";
import { added, litShape } from "./drawHelpers";
when (voidDummy) {
	import { doorSetup, doorShutdown } from "../gpu/doorGpu.ms";
}

function perspective(): Mat4 {
	return {
		m11: 1.0, m12: 0.0, m13: 0.0, m14: 0.0,
		m21: 0.0, m22: 1.0, m23: 0.0, m24: 0.0,
		m31: 0.0, m32: 0.0, m33: -1.125, m34: -1.0,
		m41: 0.0, m42: 0.0, m43: -1.125, m44: 0.0,
	};
}

function sameLists(a: Vec<PassList>, b: Vec<PassList>): boolean {
	for (let p = 0; p < 8; p++) {
		if (a[p].count != b[p].count) { return false; }
		for (let i = 0; i < a[p].count; i++) {
			if (a[p].indices[i] != b[p].indices[i] || a[p].layers[i] != b[p].layers[i] ||
				a[p].orders[i] != b[p].orders[i]) {
				return false;
			}
		}
	}
	return true;
}

// Both walks over the scene's kept list: the per-item oracle and the rows; answers how many the
// frustum excluded, or -1 when the lists or counts differ.
function agreed(scene: Scene3D, items: Vec<DrawItem>, frustum: Frustum3D): int32 {
	const context: DrawContext = scene.context;
	let o0: PassList = PassList.forPhase(Phase.Opaque);
	let o1: PassList = PassList.forPhase(Phase.Alpha);
	let o2: PassList = PassList.forPhase(Phase.Additive);
	let o3: PassList = PassList.forPhase(Phase.Decal);
	let o4: PassList = PassList.forPhase(Phase.DecalAfterToneMap);
	let o5: PassList = PassList.forPhase(Phase.BeforeToneMap);
	let o6: PassList = PassList.forPhase(Phase.AfterToneMap);
	let o7: PassList = PassList.forPhase(Phase.Overlay);
	let c0: PassList = PassList.forPhase(Phase.Opaque);
	let c1: PassList = PassList.forPhase(Phase.Alpha);
	let c2: PassList = PassList.forPhase(Phase.Additive);
	let c3: PassList = PassList.forPhase(Phase.Decal);
	let c4: PassList = PassList.forPhase(Phase.DecalAfterToneMap);
	let c5: PassList = PassList.forPhase(Phase.BeforeToneMap);
	let c6: PassList = PassList.forPhase(Phase.AfterToneMap);
	let c7: PassList = PassList.forPhase(Phase.Overlay);
	let trusted: Vec<boolean> = [];
	const expected: int32 = collectVisible(o0, o1, o2, o3, o4, o5, o6, o7,
		items, context.materials, context.meshData, frustum);
	const got: int32 = collectVisibleCulled(c0, c1, c2, c3, c4, c5, c6, c7,
		items, context.materials, context.meshData, frustum, scene.itemCulls, trusted);
	const oracle: Vec<PassList> = [o0, o1, o2, o3, o4, o5, o6, o7];
	const culled: Vec<PassList> = [c0, c1, c2, c3, c4, c5, c6, c7];
	for (let p = 0; p < 8; p++) {
		for (let i = 0; i < culled[p].count; i++) {
			if (culled[p].bins[i] != scene.itemCulls.rows[culled[p].indices[i]].bin) { return -1; }
		}
	}
	return got == expected && sameLists(culled, oracle) ? got : -1;
}

function boxContext(): DrawContext {
	const context: DrawContext = DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH);
	const mesh: MeshId = added(context, GpuMesh.fullscreen(0, 9));
	context.meshData[mesh.index] = {
		...context.meshData[mesh.index],
		bounds: Bounds3D.fromValues(-0.3, -0.25, -0.1, 0.6, 0.5, 0.2),
	};
	const state = RenderState.defaults();
	const _opaque = addMaterial(context, Material.plain(Program.Lit, state, Phase.Opaque));
	const _alpha = addMaterial(context, Material.plain(Program.Lit, state, Phase.Alpha));
	return context;
}

function worldOf(at: int32): Transform3D {
	const step: float32 = 0.05;
	const x: float32 = ((at % 121) - 60) as float32;
	const z: float32 = ((at / 121) % 81 - 60) as float32;
	const turn: float32 = ((at % 7) as float32) * 0.45;
	return {
		...Transform3D.identity(),
		position: vec3(x * step, x * step * 0.3, z * step),
		rotation: quatOfRotation(rotationY(turn) * rotationX(turn * 0.5)),
		scale: vec3(1.0 + ((at % 3) as float32), 0.2 + ((at % 5) as float32) * 0.7, 1.0),
	};
}

function sweptScene(count: int32, ref nodes: Vec<NodeId3D>): Scene3D {
	const scene = Scene3D.create(boxContext());
	for (let at = 0; at < count; at++) {
		const node = addMeshNode(scene, scene.rootId(), worldOf(at), scene.context.meshAt(0),
			scene.context.materialAt(at % 2));
		if (!node.ok) { unreachable; }
		nodes.push(node.value);
	}
	return scene;
}

test "cull rows answer as the per-item walk near every plane of two views" {
	let nodes: Vec<NodeId3D> = [];
	const scene = sweptScene(121 * 81, nodes);
	let items: Vec<DrawItem> = [];
	const _count = refresh(scene, items);
	assert scene.itemCulls.rows.length == items.length;
	const views: Vec<Mat4> = [
		perspective(), translation(-1.0, 0.5, 0.5) * rotationY(0.4) * rotationX(0.2) * perspective(),
		rotationZ(1.1) * perspective(),
	];
	for (const view of views) {
		const excluded: int32 = agreed(scene, items, Frustum3D.fromMatrix(view));
		assert excluded > 1000 && excluded < (items.length as int32) - 1000;
	}
}

test "a scene of few rows is culled in one walk" {
	let nodes: Vec<NodeId3D> = [];
	const scene = sweptScene(1000, nodes);
	let items: Vec<DrawItem> = [];
	assert refresh(scene, items) == 1000;
	const trusted: Vec<boolean> = [true];
	const shadowOnly: Vec<boolean> = [false, false];
	const frustum: Frustum3D = Frustum3D.fromMatrix(perspective());
	assert cullRanges(scene.itemCulls, frustum, trusted, shadowOnly, true).length == 1;
}

test "rows of a moved node and of changed mesh bounds still answer as the per-item walk" {
	let nodes: Vec<NodeId3D> = [];
	const scene = sweptScene(400, nodes);
	let items: Vec<DrawItem> = [];
	const _first = refresh(scene, items);
	const frustum: Frustum3D = Frustum3D.fromMatrix(perspective());
	assert agreed(scene, items, frustum) >= 0;
	const moved: NodeId3D = nodes[5];
	setLocal(scene, moved, { ...Transform3D.identity(), position: vec3(40.0, 0.0, 0.5) });
	const _second = refresh(scene, items);
	assert agreed(scene, items, frustum) >= 0;
	scene.context.meshData[0] = {
		...scene.context.meshData[0], bounds: Bounds3D.fromValues(-9.0, -9.0, -9.0, 18.0, 18.0, 18.0),
	};
	assert agreed(scene, items, frustum) >= 0;
	setLocal(scene, moved, { ...Transform3D.identity(), position: vec3(30.0, 0.0, 0.5) });
	const _third = refresh(scene, items);
	assert agreed(scene, items, frustum) >= 0;
}

test "with a shadow-only material the rows still answer as the per-item walk" {
	let nodes: Vec<NodeId3D> = [];
	const scene = sweptScene(121 * 81, nodes);
	let items: Vec<DrawItem> = [];
	const _count = refresh(scene, items);
	scene.context.materials[1] = {
		...scene.context.materials[1], castShadows: ShadowCasting.Only,
	};
	const views: Vec<Mat4> = [
		perspective(), translation(-1.0, 0.5, 0.5) * rotationY(0.4) * rotationX(0.2) * perspective(),
	];
	for (const view of views) {
		const excluded: int32 = agreed(scene, items, Frustum3D.fromMatrix(view));
		assert excluded > 500 && excluded < (items.length as int32) / 2;
	}
}

function rendererOf(context: DrawContext): Renderer {
	const made = Renderer.create(context);
	if (!made.ok) {
		console.log(`itemCullCheck: Renderer.create refused, ${made.error.toString()}`);
		unreachable;
	}
	return made.value;
}

// beginFrame on two renderers of one context, one checking item by item and one by the rows'
// pairs: -2 when they disagree, else -1 for an accepted frame or the refusal's error.
function framesAgree(scene: Scene3D, items: Vec<DrawItem>): int32 {
	const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	const perItem: Renderer = rendererOf(scene.context);
	const byRows: Renderer = rendererOf(scene.context);
	const expected = beginFrame(perItem, items, camera, lights);
	const got = beginFrame(byRows, items, camera, lights, scene.itemCulls);
	if (expected.ok != got.ok) { return -2; }
	if (!expected.ok && !got.ok) {
		return expected.error == got.error ? expected.error as int32 : -2;
	}
	if (perItem.readsTime != byRows.readsTime || perItem.drawn.length != byRows.drawn.length) {
		return -2;
	}
	for (let i = 0; i < (perItem.drawn.length as int32); i++) {
		if (perItem.drawn[i].bits() != byRows.drawn[i].bits()) { return -2; }
	}
	return -1;
}

function litScene(count: int32, ref nodes: Vec<NodeId3D>): Scene3D {
	const context: DrawContext = DrawContext.withGrowingUniforms(RENDERER_UNIFORM_LENGTH);
	const mesh: MeshId = added(context, litShape());
	const state = RenderState.defaults();
	const block = reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
	if (!block.ok) {
		console.log("itemCullCheck: the material block was refused");
		unreachable;
	}
	const _lit = addMaterial(context, {
		...Material.keyed(ProgramKey.of(Program.Lit), state, Phase.Opaque), uniforms: block.value,
	});
	const _copy = addMaterial(context, Material.plain(Program.Copy, state, Phase.Opaque));
	const scene = Scene3D.create(context);
	for (let at = 0; at < count; at++) {
		const node = addMeshNode(scene, scene.rootId(), worldOf(at), mesh, context.materialAt(0));
		if (!node.ok) { unreachable; }
		nodes.push(node.value);
	}
	return scene;
}

// Accepted frames make the renderer's stand-in textures, so this runs on the dummy device.
when (voidDummy) {
	test "a frame checked by the rows' pairs accepts and refuses as the per-item frame" {
		doorSetup(null, null, 2, 0, 1);
		let nodes: Vec<NodeId3D> = [];
		const scene = litScene(50, nodes);
		let items: Vec<DrawItem> = [];
		const _first = refresh(scene, items);
		assert scene.itemCulls.itemChecks == 0;
		const accepted: int32 = framesAgree(scene, items);
		if (accepted != -1) { console.log(`itemCullCheck: the lit frame answered ${accepted}`); }
		assert accepted == -1;
		assert setMaterialOf(scene, nodes[17], scene.context.materialAt(1)).ok;
		const _second = refresh(scene, items);
		assert scene.itemCulls.itemChecks == 0;
		const refused: int32 = framesAgree(scene, items);
		assert refused >= 0;
		assert setMaterialOf(scene, nodes[17], scene.context.materialAt(0)).ok;
		const _third = refresh(scene, items);
		assert framesAgree(scene, items) == -1;
		assert setMeshRange(scene, nodes[3], { base: 0, count: 0 }).ok;
		const _fourth = refresh(scene, items);
		assert scene.itemCulls.itemChecks == 1;
		assert framesAgree(scene, items) == -1;
		doorShutdown();
	}
}
