import { Mat4, vec3, identity, scaling, translation } from "../math/math3d";
import { Camera3D, CameraView, CameraError, ProjectionKind, CAMERA_BLOCK_LENGTH,
	CAMERA_PROJECTION_X, CAMERA_PROJECTION_Y, CAMERA_EYE, CAMERA_NEAR } from "../void3d/camera";
import {
	MeshLod, MeshLodRange, MeshLodRanges, MeshLodPick, MeshLodError, pickFor,
} from "../void3d/meshLod";
import { Bounds3D } from "../void3d/bounds";
import { MeshData } from "../void3d/meshData";
import { Frustum3D } from "../void3d/frustum";
import {
	DrawContext, DrawItem, GpuMesh, MeshId, MaterialId, addMaterial, addMesh, reserveUniforms,
} from "../void3d/draw";
import { Material, Phase, ShadowCasting } from "../void3d/material";
import { RenderState } from "../gpu/state";
import {
	Program, VERTEX_UNIFORM_LENGTH, MATERIAL_UNIFORM_SLOT,
	MATERIAL_UNIFORM_LENGTH,
} from "../void3d/gpu3d";
import { Renderer, RendererError, RENDERER_UNIFORM_LENGTH, pickMeshLods } from "../void3d/renderer";
import {
	Scene3D, NodeId3D, SceneError, Transform3D, addMeshNode, addLodMeshNode, setForcedLod,
	setInheritLod, setMeshOf, refresh,
} from "../void3d/scene";
import {
	PassList, collectCasters, collectVisible, filterFrustum,
} from "../void3d/passList";
import { added, collect, litShape } from "./drawHelpers";
import { approx } from "./helpers";

function twoLevels(): MeshLod {
	const made = MeshLod.create(2, [0.5], 0.1);
	if (!made.ok) { unreachable; }
	return made.value;
}

function nineElements(lodCount: int32, elementCount: int64): MeshLodRanges {
	const made = MeshLodRanges.fromElementRanges(lodCount, 1, elementCount,
		[{ base: 0, count: 6 }, { base: 6, count: 3 }]);
	if (!made.ok) { unreachable; }
	return made.value;
}

function pickOf(forcedLod: int32): MeshLodPick {
	return {
		config: twoLevels(), ranges: nineElements(2, 9), material: 0,
		boundsCenter: vec3(0.0, 0.0, 0.0), boundsRadius: 1.0, forcedLod: forcedLod,
	};
}

function pickedAt(pick: MeshLodPick, world: Mat4): Result<MeshLodRange | null, MeshLodError> {
	return pick.pickFor(world, vec3(0.0, 0.0, 0.0), 1.0, 1.0, 0.1, 1.0);
}

function rangeAt(forcedLod: int32, world: Mat4): MeshLodRange | null {
	const picked = pickedAt(pickOf(forcedLod), world);
	if (!picked.ok) { unreachable; }
	return picked.value;
}

test "a pick chooses the level by screen ratio, scaled by the world, and culls below the floor" {
	const near = rangeAt(-1, translation(0.0, 0.0, -1.0));
	assert near !== null && near.base == 0 && near.count == 6;
	const far = rangeAt(-1, translation(0.0, 0.0, -3.0));
	assert far !== null && far.base == 6 && far.count == 3;
	const scaled = rangeAt(-1, { ...scaling(2.0, 2.0, 2.0), m43: -3.0 });
	assert scaled !== null && scaled.base == 0;
	assert rangeAt(-1, translation(0.0, 0.0, -20.0)) === null;
}

test "a forced level overrides the distance and a level past the count hides the mesh" {
	const forced = rangeAt(1, translation(0.0, 0.0, -1.0));
	assert forced !== null && forced.base == 6;
	assert rangeAt(2, translation(0.0, 0.0, -1.0)) === null;
}

test "a mirrored world picks the level its size picks unmirrored" {
	for (const depth of [-1.0, -3.0, -20.0]) {
		const plain = rangeAt(-1, { ...scaling(1.0, 2.0, 1.0), m43: depth as float32 });
		const mirrored = rangeAt(-1, { ...scaling(1.0, -2.0, 1.0), m43: depth as float32 });
		assert (plain === null) == (mirrored === null);
		if (plain !== null && mirrored !== null) { assert plain.base == mirrored.base; }
	}
}

test "a pick measures from the centre of the bounds, not from the mesh's pivot" {
	const pick: MeshLodPick = { ...pickOf(-1), boundsCenter: vec3(10.0, 0.0, 0.0) };
	const beside = pickedAt(pick, translation(-10.0, 0.0, -1.0));
	assert beside.ok && beside.value !== null && beside.value.base == 0;
	const behind = pickedAt(pick, translation(-10.0, 0.0, -3.0));
	assert behind.ok && behind.value !== null && behind.value.base == 6;
	const turned = pickedAt(pick, { ...scaling(-1.0, 1.0, 1.0), m41: 10.0, m43: -3.0 });
	assert turned.ok && turned.value !== null && turned.value.base == 6;
}

function perspective(): Camera3D {
	return {
		position: vec3(1.0, 2.0, 3.0), yaw: 0.0, pitch: 0.0, nearPlane: 0.5, farPlane: 11.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 1.5707963267948966 },
	};
}

function viewOf(camera: Camera3D): CameraView {
	const view: Result<CameraView, CameraError> = camera.resolve(800, 400);
	if (!view.ok) { unreachable; }
	return view.value;
}

test "the camera block carries the projection diagonal, the eye and the near plane" {
	const view = viewOf(perspective());
	assert approx(view.projectionX, 0.5) && approx(view.projectionY, 1.0);
	let block: Vec<float32> = new Array(CAMERA_BLOCK_LENGTH);
	view.writeCameraBlock(block);
	assert approx(block[CAMERA_PROJECTION_X], 0.5) && approx(block[CAMERA_PROJECTION_Y], 1.0);
	assert block[CAMERA_NEAR] == 0.5;
	assert block[CAMERA_EYE] == 1.0 && block[CAMERA_EYE + 1] == 2.0 && block[CAMERA_EYE + 2] == 3.0;
}

function shadowedContext(): DrawContext {
	const context: DrawContext = DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH);
	const mesh: MeshId = added(context, GpuMesh.fullscreen(0, 9));
	context.meshData[mesh.index] = {
		...context.meshData[mesh.index],
		bounds: Bounds3D.fromPoints(vec3(-1.0, 0.0, 0.0), vec3(1.0, 0.0, 0.0)),
	};
	const _short: MeshId = added(context, GpuMesh.fullscreen(0, 3));
	const casting: Material = Material.plain(Program.Lit, RenderState.defaults(), Phase.Opaque)
		.withShadows(ShadowCasting.On, false);
	const _material = addMaterial(context, casting);
	return context;
}

function lodNode(scene: Scene3D, depth: float32, parent: NodeId3D | null = null): NodeId3D {
	const node = addLodMeshNode(scene, parent ?? scene.rootId(), Transform3D.fromTranslation(
		vec3(0.0, 0.0, depth)), scene.context.meshAt(0), scene.context.materialAt(0),
		twoLevels(), nineElements(2, 9), 0);
	if (!node.ok) { unreachable; }
	return node.value;
}

function pickerOf(context: DrawContext): Renderer {
	const made = Renderer.create(context);
	if (!made.ok) { unreachable; }
	return made.value;
}

function pickedFrom(renderer: Renderer, ref items: Vec<DrawItem>): Result<void, RendererError> {
	let camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	viewOf({ ...perspective(), position: vec3(0.0, 0.0, 0.0) }).writeCameraBlock(camera);
	return pickMeshLods(renderer, items, camera);
}

test "a LOD node's item draws level zero until a frame picks its level" {
	const scene = Scene3D.create(shadowedContext());
	const _node = lodNode(scene, -3.0);
	let items: Vec<DrawItem> = [];
	const _count = refresh(scene, items);
	assert items.length == 1;
	const before = items[0].range;
	assert before !== null && before.base == 0 && before.count == 6;
	assert pickedFrom(pickerOf(scene.context), items).ok;
	const after = items[0].range;
	assert after !== null && after.base == 6 && after.count == 3 && !items[0].lodCulled;
	const pick = items[0].lod;
	assert pick !== null && approx(pick.boundsRadius as float32, 1.0);
}

test "a LOD node given another mesh measures that mesh's bounds" {
	const context: DrawContext = shadowedContext();
	const aside: MeshId = added(context, GpuMesh.fullscreen(0, 9));
	context.meshData[aside.index] = {
		...context.meshData[aside.index],
		bounds: Bounds3D.fromPoints(vec3(9.0, 0.0, 0.0), vec3(11.0, 0.0, 0.0)),
	};
	const scene = Scene3D.create(context);
	const node = lodNode(scene, -3.0);
	assert setMeshOf(scene, node, aside).ok;
	let items: Vec<DrawItem> = [];
	const _count = refresh(scene, items);
	assert pickedFrom(pickerOf(context), items).ok && items[0].lodCulled;
}

test "a LOD node refuses a table that does not fit its mesh" {
	const scene = Scene3D.create(shadowedContext());
	const at: Transform3D = Transform3D.identity();
	const mesh: MeshId = scene.context.meshAt(0);
	const material: MaterialId = scene.context.materialAt(0);
	const threeLevels = MeshLod.create(3, [0.5, 0.2], 0.1);
	assert threeLevels.ok;
	const counts = addLodMeshNode(scene, scene.rootId(), at, mesh, material,
		threeLevels.value, nineElements(2, 9), 0);
	assert !counts.ok && counts.error == SceneError.MeshLod;
	const elements = addLodMeshNode(scene, scene.rootId(), at, mesh, material,
		twoLevels(), nineElements(2, 12), 0);
	assert !elements.ok && elements.error == SceneError.MeshLod;
	const slot = addLodMeshNode(scene, scene.rootId(), at, mesh, material,
		twoLevels(), nineElements(2, 9), 1);
	assert !slot.ok && slot.error == SceneError.MeshLod;
	const node = lodNode(scene, -3.0);
	const shorter = setMeshOf(scene, node, scene.context.meshAt(1));
	assert !shorter.ok && shorter.error == SceneError.MeshLod;
}

test "a forced level is refused on a plain node and below minus one" {
	const scene = Scene3D.create(shadowedContext());
	const plain = addMeshNode(scene, scene.rootId(), Transform3D.identity(),
		scene.context.meshAt(0), scene.context.materialAt(0));
	assert plain.ok;
	const unpicked = setForcedLod(scene, plain.value, 0);
	assert !unpicked.ok && unpicked.error == SceneError.MeshLod;
	const uninherited = setInheritLod(scene, plain.value, true);
	assert !uninherited.ok && uninherited.error == SceneError.MeshLod;
	const node = lodNode(scene, -3.0);
	const below = setForcedLod(scene, node, -2);
	assert !below.ok && below.error == SceneError.MeshLod;
	assert setForcedLod(scene, node, 1).ok;
}

function nearChildBase(inherit: boolean, forcedParent: boolean, steady: boolean): int32 {
	const scene = Scene3D.create(shadowedContext());
	const parent = lodNode(scene, -3.0);
	const child = lodNode(scene, 2.0, parent);
	const grandchild = addMeshNode(scene, child, Transform3D.identity(),
		scene.context.meshAt(0), scene.context.materialAt(0));
	if (!grandchild.ok || !setInheritLod(scene, parent, inherit).ok) { unreachable; }
	if (forcedParent && !setForcedLod(scene, parent, 1).ok) { unreachable; }
	let items: Vec<DrawItem> = [];
	const _count = refresh(scene, items);
	if (steady) { const _again = refresh(scene, items); }
	if (items.length != 3 || items[2].lod !== null || items[2].lodSource !== null) { return -1; }
	if (!pickedFrom(pickerOf(scene.context), items).ok) { return -1; }
	const range = items[1].range;
	return items[1].lodCulled || range === null ? -1 : range.base;
}

test "a mesh that inherits its LOD hands its screen ratio to the LOD meshes below it" {
	assert nearChildBase(false, false, false) == 0;
	assert nearChildBase(true, false, false) == 6;
	assert nearChildBase(true, true, false) == 6;
	assert nearChildBase(true, false, true) == 6;
}

test "an inheriting mesh keeps its own ratio and the topmost inheriting mesh wins" {
	const scene = Scene3D.create(shadowedContext());
	const top = lodNode(scene, -3.0);
	const middle = lodNode(scene, 2.0, top);
	const _bottom = lodNode(scene, 0.0, middle);
	assert setInheritLod(scene, top, true).ok && setInheritLod(scene, middle, true).ok;
	let items: Vec<DrawItem> = [];
	const _count = refresh(scene, items);
	assert items[0].lodSource === null && items[1].lodSource == 0 && items[2].lodSource == 0;
	assert pickedFrom(pickerOf(scene.context), items).ok;
	assert items[1].lodRatio == items[0].lodRatio && items[2].lodRatio == items[0].lodRatio;
	const bottom = items[2].range;
	assert bottom !== null && bottom.base == 6;
}

test "a pick whose source is not picked before it in the same list is refused" {
	const scene = Scene3D.create(shadowedContext());
	const parent = lodNode(scene, -3.0);
	const _child = lodNode(scene, 2.0, parent);
	assert setInheritLod(scene, parent, true).ok;
	let items: Vec<DrawItem> = [];
	const _count = refresh(scene, items);
	assert items[1].lodSource == 0;
	const renderer = pickerOf(scene.context);
	let reordered: Vec<DrawItem> = [items[1], items[0]];
	const early = pickedFrom(renderer, reordered);
	assert !early.ok && early.error == RendererError.MeshLod;
	let orphan: Vec<DrawItem> = [items[1]];
	const missing = pickedFrom(renderer, orphan);
	assert !missing.ok && missing.error == RendererError.MeshLod;
}

function excludedBy(list: PassList, items: Vec<DrawItem>, context: DrawContext): int32 {
	let kept: PassList = list;
	const frustum = Frustum3D.fromMatrix(viewOf({ ...perspective(), position: vec3(0.0, 0.0, 0.0) })
		.viewProj);
	return filterFrustum(kept, items, context.meshData, frustum);
}

test "a culled pick leaves both the colour and the shadow pass lists" {
	const scene = Scene3D.create(shadowedContext());
	const node = lodNode(scene, -3.0);
	let items: Vec<DrawItem> = [];
	const _count = refresh(scene, items);
	const renderer: Renderer = pickerOf(scene.context);
	for (const level of [-1, 2]) {
		assert setForcedLod(scene, node, level).ok;
		assert pickedFrom(renderer, items).ok;
		assert items[0].lodCulled == (level == 2);
		let colour: PassList = PassList.forPhase(Phase.Opaque);
		collect(colour, items, scene.context.materials);
		let casters: PassList = PassList.forPhase(Phase.Opaque);
		collectCasters(casters, items, scene.context.materials);
		assert colour.count == 1 && casters.count == 1;
		const expected: int32 = level == 2 ? 1 : 0;
		assert excludedBy(colour, items, scene.context) == expected;
		assert excludedBy(casters, items, scene.context) == expected;
	}
}

struct LitFrame {
	began: Result<void, RendererError>;
	published: boolean;
}

function litFrame(world: Mat4): LitFrame {
	let context: DrawContext =
		DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH);
	const made = Renderer.create(context);
	if (!made.ok) { unreachable; }
	const renderer: Renderer = made.value;
	const mesh = addMesh(context, litShape());
	const block = reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
	if (!block.ok) { unreachable; }
	const material = addMaterial(context, {
		...Material.plain(Program.Lit, RenderState.defaults(), Phase.Opaque), uniforms: block.value,
	});
	if (!mesh.ok || !material.ok) { unreachable; }
	const ranges = MeshLodRanges.fromElementRanges(2, 1, 0,
		[{ base: 0, count: 0 }, { base: 0, count: 0 }]);
	if (!ranges.ok) { unreachable; }
	const pick: MeshLodPick = {
		config: twoLevels(), ranges: ranges.value, material: 0,
		boundsCenter: vec3(0.0, 0.0, 0.0), boundsRadius: 1.0, forcedLod: -1,
	};
	const item: DrawItem = { mesh: mesh.value, material: material.value, world: world, lod: pick };
	let camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	viewOf(perspective()).writeCameraBlock(camera);
	const before: int32 = renderer.generation;
	let items: Vec<DrawItem> = [item];
	const began = pickMeshLods(renderer, items, camera);
	return { began: began, published: renderer.generation != before };
}

test "a frame picks a mirrored LOD item, and is refused before it is published over a NaN world" {
	assert litFrame(scaling(-1.0, 1.0, 1.0)).began.ok;
	const nan: float32 = (0.0 / 0.0) as float32;
	const broken = litFrame({ ...identity(), m11: nan });
	assert !broken.began.ok && broken.began.error == RendererError.MeshLod;
	assert !broken.published;
}

function placed(material: int32, x: float32, order: int32, lod: MeshLodPick | null): DrawItem {
	return {
		mesh: { store: 0, index: 0, generation: 1 },
		material: { store: 0, index: material, generation: 1 },
		world: translation(x, 0.0, 0.5), order: order, lod: lod,
	};
}

function sameList(a: PassList, b: PassList): boolean {
	if (a.count != b.count) { return false; }
	for (let i = 0; i < a.count; i++) {
		if (a.indices[i] != b.indices[i] || a.layers[i] != b.layers[i] ||
			a.orders[i] != b.orders[i]) {
			return false;
		}
	}
	return true;
}

function phaseLists(): Vec<PassList> {
	return [
		PassList.forPhase(Phase.Opaque), PassList.forPhase(Phase.Alpha),
		PassList.forPhase(Phase.Additive), PassList.forPhase(Phase.Decal),
		PassList.forPhase(Phase.DecalAfterToneMap), PassList.forPhase(Phase.BeforeToneMap),
		PassList.forPhase(Phase.AfterToneMap), PassList.forPhase(Phase.Overlay),
	];
}

function walked(
	ref lists: Vec<PassList>, items: Vec<DrawItem>, materials: Vec<Material>,
	meshes: Vec<MeshData>, frustum: Frustum3D,
): int32 {
	return collectVisible(lists[0], lists[1], lists[2], lists[3], lists[4], lists[5], lists[6], lists[7],
		items, materials, meshes, frustum);
}

test "one walk lists what collect then filterFrustum leave, in every phase" {
	const state = RenderState.defaults();
	const materials: Vec<Material> = [
		Material.plain(Program.Lit, state, Phase.Opaque),
		{ ...Material.plain(Program.Lit, state, Phase.Alpha), layer: 2 },
		Material.plain(Program.Lit, state, Phase.Additive),
		Material.plain(Program.Lit, state, Phase.Decal),
		Material.plain(Program.Lit, state, Phase.DecalAfterToneMap),
		Material.plain(Program.Lit, state, Phase.Opaque).withShadows(ShadowCasting.Only, false),
	];
	const meshes: Vec<MeshData> = [{
		vertices: [], indices: [], bounds: Bounds3D.fromValues(-0.25, -0.25, -0.25, 0.5, 0.5, 0.5),
	}];
	const items: Vec<DrawItem> = [
		placed(0, 0.0, 0, null), placed(1, 0.0, 3, null), placed(0, 99.0, 0, null),
		placed(5, 0.0, 0, null), { ...placed(2, 0.0, 0, pickOf(-1)), lodCulled: true }, placed(3, 0.0, 1, null),
		placed(4, 0.0, 2, null), placed(0, 0.0, 4, pickOf(-1)), placed(1, 99.0, 0, null),
	];
	const frustum: Frustum3D = Frustum3D.fromMatrix(identity());
	let old: Vec<PassList> = phaseLists();
	let oldExcluded: int32 = 0;
	for (let p = 0; p < 8; p++) {
		collect(old[p], items, materials);
		oldExcluded = oldExcluded + filterFrustum(old[p], items, meshes, frustum);
	}
	let fused: Vec<PassList> = phaseLists();
	assert walked(fused, items, materials, meshes, frustum) == oldExcluded && oldExcluded == 3;
	for (let p = 0; p < 8; p++) { assert sameList(fused[p], old[p]); }
	assert fused[0].count == 2 && fused[0].indices[1] == 7 && fused[0].orders[1] == 4;
	assert fused[1].count == 1 && fused[1].layers[0] == 2 && fused[2].count == 0;
	assert fused[3].indices[0] == 5 && fused[4].indices[0] == 6;
	const fewer: Vec<DrawItem> = [items[7], items[1]];
	assert walked(fused, fewer, materials, meshes, frustum) == 0;
	assert fused[0].count == 1 && fused[0].indices[0] == 0 && fused[0].orders[0] == 4;
	assert fused[1].count == 1 && fused[1].indices[0] == 1 && fused[3].count == 0;
}

function pickedEither(
	scene: Scene3D, picker: Renderer, ref items: Vec<DrawItem>, rows: boolean,
): boolean {
	let camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	viewOf({ ...perspective(), position: vec3(0.0, 0.0, 0.0) }).writeCameraBlock(camera);
	return pickMeshLods(picker, items, camera, rows ? scene.itemCulls : null).ok;
}

test "picking over the cull rows' LOD list picks as over every item" {
	const scene = Scene3D.create(shadowedContext());
	const top = lodNode(scene, -3.0);
	const middle = lodNode(scene, 2.0, top);
	const _plain = addMeshNode(scene, middle, Transform3D.identity(),
		scene.context.meshAt(0), scene.context.materialAt(0));
	const _far = lodNode(scene, -40.0);
	const _near = lodNode(scene, -1.0, middle);
	assert setInheritLod(scene, top, true).ok;
	let items: Vec<DrawItem> = [];
	const _count = refresh(scene, items);
	assert scene.itemCulls.lods.length == 4;
	let every: Vec<DrawItem> = [];
	for (const item of items) { every.push(item); }
	const picker: Renderer = pickerOf(scene.context);
	assert pickedEither(scene, picker, every, false) && pickedEither(scene, picker, items, true);
	for (let i = 0; i < (items.length as int32); i++) {
		const a = items[i].range;
		const b = every[i].range;
		assert items[i].lodCulled == every[i].lodCulled && items[i].lodRatio == every[i].lodRatio;
		assert a === null ? b === null : b !== null && a.base == b.base && a.count == b.count;
	}
}
