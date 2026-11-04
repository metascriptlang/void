import {
	Mat4, vec3, translation, rotationX, rotationY, rotationZ, quatOfRotation,
} from "../math/math3d";
import { Bounds3D } from "../void3d/bounds";
import { Frustum3D } from "../void3d/frustum";
import {
	DrawContext, DrawItem, GpuMesh, MeshId, addMaterial,
} from "../void3d/draw";
import { Material, Phase } from "../void3d/material";
import { RenderState } from "../gpu/state";
import { Program } from "../void3d/gpu3d";
import { RENDERER_UNIFORM_LENGTH } from "../void3d/renderer";
import {
	Scene3D, NodeId3D, Transform3D, addMeshNode, refresh, setLocal,
} from "../void3d/scene";
import { PassList, collectVisible, collectVisibleCulled } from "../void3d/passList";
import { added } from "./drawHelpers";

function perspective(): Mat4 {
	return {
		m11: 1.0, m12: 0.0, m13: 0.0, m14: 0.0,
		m21: 0.0, m22: 1.0, m23: 0.0, m24: 0.0,
		m31: 0.0, m32: 0.0, m33: -1.125, m34: -1.0,
		m41: 0.0, m42: 0.0, m43: -1.125, m44: 0.0,
	};
}

function phaseLists(): Vec<PassList> {
	return [
		PassList.forPhase(Phase.Opaque), PassList.forPhase(Phase.Alpha),
		PassList.forPhase(Phase.Additive), PassList.forPhase(Phase.Decal),
		PassList.forPhase(Phase.DecalAfterToneMap),
	];
}

function sameLists(a: Vec<PassList>, b: Vec<PassList>): boolean {
	for (let p = 0; p < 5; p++) {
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
	let oracle: Vec<PassList> = phaseLists();
	let culled: Vec<PassList> = phaseLists();
	let trusted: Vec<boolean> = [];
	const expected: int32 = collectVisible(oracle[0], oracle[1], oracle[2], oracle[3], oracle[4],
		items, context.materials, context.meshData, frustum);
	const got: int32 = collectVisibleCulled(culled[0], culled[1], culled[2], culled[3], culled[4],
		items, context.materials, context.meshData, frustum, scene.itemCulls, trusted);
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
