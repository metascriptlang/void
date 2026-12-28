import { vec3, vec4, identity } from "../math/math3d";
import {
	DrawContext, DrawItem, MESH_INSTANCE_STRIDE, MeshId, addMaterial, drawnFor, reserveUniforms, sameBatch,
} from "../void3d/draw";
import { Material, Phase, ShadowCasting, UniformBlock } from "../void3d/material";
import { UniformError } from "../void3d/uniformPool";
import { RenderState } from "../gpu/state";
import {
	Program, ProgramKey, ProgramError, Preset, bits, drawnIn, declares, withShadowed,
	MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH,
} from "../void3d/gpu3d";
import { GPU3D_PROGRAM_TABLE_LENGTH, PROGRAM_KEYS } from "../void3d/programTableData.ms";
import { Bounds3D } from "../void3d/bounds";
import { RENDERER_UNIFORM_LENGTH } from "../void3d/renderer";
import {
	DirShadowMap, ShadowError, DIR_SHADOW_UNIFORM_LENGTH, castsAll,
} from "../void3d/dirShadowMap";
import { PassList, collectCasters, sortByMaterial } from "../void3d/passList";
import {
	Scene3D, NodeId3D, Transform3D, addMeshNode, refresh, setCastShadows, setMeshColor, setReceiveShadows,
} from "../void3d/scene";
import { added, litShape } from "./drawHelpers";
import { sameElements as same } from "./helpers";

function sharedContext(): DrawContext {
	const context: DrawContext = DrawContext.withUniformCapacity(
		RENDERER_UNIFORM_LENGTH + 3 * DIR_SHADOW_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH,
	);
	const mesh: MeshId = added(context, litShape());
	context.meshData[mesh.index] = {
		...context.meshData[mesh.index],
		bounds: Bounds3D.fromPoints(vec3(-1.0, 0.0, 0.0), vec3(1.0, 0.0, 0.0)),
	};
	const block: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
	if (!block.ok) { unreachable; }
	const receiving: Material = {
		...Material.plain(Program.Lit, RenderState.defaults(), Phase.Opaque)
			.withShadows(ShadowCasting.On, true),
		uniforms: block.value,
	};
	const made = addMaterial(context, receiving);
	if (!made.ok) { unreachable; }
	return context;
}

function sharedItem(context: DrawContext): DrawItem {
	return {
		mesh: { store: context.serial, index: 0, generation: 1 },
		material: { store: context.serial, index: 0, generation: 1 },
		world: identity(),
	};
}

function casterIndices(items: Borrow<Vec<DrawItem>>, context: DrawContext): Vec<int32> {
	let list: PassList = PassList.forPhase(Phase.Opaque);
	collectCasters(list, items, context.materials);
	let indices: Vec<int32> = [];
	for (let i = 0; i < list.count; i++) { indices.push(list.indices[i]); }
	return indices;
}

test "one node of several that share a material stops casting; the others still cast" {
	const context: DrawContext = sharedContext();
	const all: Vec<DrawItem> = [sharedItem(context), sharedItem(context), sharedItem(context)];
	assert same(casterIndices(all, context), [0, 1, 2]);
	const one: Vec<DrawItem> = [
		sharedItem(context), { ...sharedItem(context), notShadowCaster: true }, sharedItem(context),
	];
	assert same(casterIndices(one, context), [0, 2]);
}

test "a node that casts cannot make a material that does not cast draw in the shadow pass" {
	const context: DrawContext = sharedContext();
	context.materials[0].castShadows = ShadowCasting.Off;
	const one: Vec<DrawItem> = [sharedItem(context)];
	assert casterIndices(one, context).length == 0;
}

test "the sun, spot and cube maps count only the nodes that cast" {
	const context: DrawContext = sharedContext();
	const maps: Vec<Result<DirShadowMap, ShadowError>> = [
		DirShadowMap.create(context, 64), DirShadowMap.createSpot(context, 64),
		DirShadowMap.createCube(context, 64),
	];
	const items: Vec<DrawItem> = [
		sharedItem(context), { ...sharedItem(context), notShadowCaster: true }, sharedItem(context),
	];
	for (const map of maps) {
		if (!map.ok) { unreachable; }
		const counted: Result<int32, ProgramError> = map.value.castsAll(items);
		assert counted.ok && counted.value == 2;
		const all: Vec<DrawItem> =
			[sharedItem(context), sharedItem(context), sharedItem(context)];
		const control: Result<int32, ProgramError> = map.value.castsAll(all);
		assert control.ok && control.value == 3;
	}
}

function nodeOf(scene: Scene3D): NodeId3D {
	const node = addMeshNode(scene, scene.rootId(), Transform3D.identity(),
		{ store: scene.context.serial, index: 0, generation: 1 },
		{ store: scene.context.serial, index: 0, generation: 1 });
	if (!node.ok) { unreachable; }
	return node.value;
}

test "a scene node's cast and receive reach its item, on the first walk and on a later refresh" {
	const scene = Scene3D.create(sharedContext());
	const first: NodeId3D = nodeOf(scene);
	const second: NodeId3D = nodeOf(scene);
	setCastShadows(scene, second, false);
	let items: Vec<DrawItem> = [];
	const _count = refresh(scene, items);
	assert items.length == 2;
	assert !items[0].notShadowCaster && items[1].notShadowCaster;
	assert !items[0].notShadowReceiver && !items[1].notShadowReceiver;
	setReceiveShadows(scene, first, false);
	setCastShadows(scene, second, true);
	const _again = refresh(scene, items);
	assert items[0].notShadowReceiver && !items[0].notShadowCaster;
	assert !items[1].notShadowCaster && !items[1].notShadowReceiver;
}

test "a scene node's colour reaches its row and leaves the nodes that share its mesh one batch" {
	const scene = Scene3D.create(sharedContext());
	const plain: NodeId3D = nodeOf(scene);
	const red: NodeId3D = nodeOf(scene);
	setMeshColor(scene, red, vec4(1.0, 0.25, 0.5, 0.75));
	let items: Vec<DrawItem> = [];
	const _count = refresh(scene, items);
	const rows: Vec<float32> = scene.itemCulls.worldRows;
	const second: int32 = MESH_INSTANCE_STRIDE + 12;
	assert same(rows[12..16], [1.0, 1.0, 1.0, 1.0]);
	assert same(rows[second..second + 4], [1.0, 0.25, 0.5, 0.75]);
	assert items[0].sameBatch(items[1]) && scene.itemCulls.rows[0].bin == scene.itemCulls.rows[1].bin;
	setMeshColor(scene, red, null);
	setMeshColor(scene, plain, vec4(0.0, 0.5, 0.0, 1.0));
	const _again = refresh(scene, items);
	assert same(scene.itemCulls.worldRows[12..16], [0.0, 0.5, 0.0, 1.0]);
	assert same(scene.itemCulls.worldRows[second..second + 4], [1.0, 1.0, 1.0, 1.0]);
}

function drawnUnder(material: Material, preset: Preset, shadowMap: boolean): Vec<ProgramKey> {
	const drawn: Result<ProgramKey, ProgramError> = drawnIn(material.program, preset, shadowMap);
	if (!drawn.ok) { unreachable; }
	return [drawn.value];
}

test "under a shadow map one node of a shared receiving material draws without the lookup" {
	const context: DrawContext = sharedContext();
	const items: Vec<DrawItem> = [
		sharedItem(context), { ...sharedItem(context), notShadowReceiver: true },
		sharedItem(context),
	];
	for (const preset of [Preset.Core, Preset.PixelArt]) {
		const drawn: Vec<ProgramKey> = drawnUnder(context.materials[0], preset, true);
		const receives: ProgramKey = items[0].programOf(drawn);
		const refuses: ProgramKey = items[1].programOf(drawn);
		assert receives.shadowed && !refuses.shadowed && declares(refuses);
		const unshadowed: ProgramKey = { ...receives, shadowed: false };
		assert refuses == unshadowed;
		assert items[2].programOf(drawn) == receives;
		let opaque: PassList = PassList.forPhase(Phase.Opaque);
		collectCasters(opaque, items, context.materials);
		sortByMaterial(opaque, items, drawn, context.materials);
		assert opaque.indices[0] == 1 || opaque.indices[2] == 1;
		const plain: Vec<ProgramKey> = drawnUnder(context.materials[0], preset, false);
		assert !items[0].programOf(plain).shadowed && items[1].programOf(plain) == plain[0];
	}
	assert !items[0].sameBatch(items[1]) && items[0].sameBatch(items[2]);
}

test "every shadowed program the build declares has its unshadowed twin" {
	const shadowedBit: int32 = 1 << 9;
	const pcf5Bit: int32 = 1 << 27;
	let declared: Set<int32> = new Set();
	for (let i = 0; i < GPU3D_PROGRAM_TABLE_LENGTH; i++) { declared.add(PROGRAM_KEYS[i]); }
	let twins: int32 = 0;
	for (let i = 0; i < GPU3D_PROGRAM_TABLE_LENGTH; i++) {
		const bits: int32 = PROGRAM_KEYS[i];
		if ((bits & shadowedBit) == 0) { continue; }
		assert declared.has(bits & ~shadowedBit & ~pcf5Bit);
		twins = twins + 1;
	}
	assert twins > 0;
}

test "every shadowed program has its Pcf5 twin, and only a shadowed one has one" {
	const shadowedBit: int32 = 1 << 9;
	const pcf5Bit: int32 = 1 << 27;
	const pcf5Lit: ProgramKey = { ...ProgramKey.of(Program.Lit), shadowPcf5: true };
	assert pcf5Lit.bits() == pcf5Bit;
	let declared: Set<int32> = new Set();
	for (let i = 0; i < GPU3D_PROGRAM_TABLE_LENGTH; i++) { declared.add(PROGRAM_KEYS[i]); }
	let twins: int32 = 0;
	for (let i = 0; i < GPU3D_PROGRAM_TABLE_LENGTH; i++) {
		const bits: int32 = PROGRAM_KEYS[i];
		if ((bits & pcf5Bit) != 0) {
			assert (bits & shadowedBit) != 0 && declared.has(bits & ~pcf5Bit);
		} else if ((bits & shadowedBit) != 0) {
			assert declared.has(bits | pcf5Bit);
			twins = twins + 1;
		}
	}
	assert twins > 0;
}

test "a frame whose sun samples with Pcf5 draws its receivers with the Pcf5 twin, and nothing else" {
	const receiver: ProgramKey = ProgramKey.of(Program.LitTextured).withShadowed();
	const pcf5: Result<ProgramKey, ProgramError> = drawnIn(receiver, Preset.Core, true, false, true);
	assert pcf5.ok && pcf5.value.shadowed && pcf5.value.shadowPcf5;
	const pcf: Result<ProgramKey, ProgramError> = drawnIn(receiver, Preset.Core, true, false, false);
	assert pcf.ok && pcf.value.shadowed && !pcf.value.shadowPcf5;
	const noMap: Result<ProgramKey, ProgramError> = drawnIn(receiver, Preset.Core, false, false, true);
	assert noMap.ok && !noMap.value.shadowed && !noMap.value.shadowPcf5;
	const plain: Result<ProgramKey, ProgramError> =
		drawnIn(ProgramKey.of(Program.LitTextured), Preset.Core, true, false, true);
	assert plain.ok && !plain.value.shadowPcf5;
	const refused: ProgramKey = drawnFor(pcf5.value, true, false);
	assert !refused.shadowed && !refused.shadowPcf5 && declares(refused);
}

when (voidDummy || (macos && !voidVulkan && !voidGlCore) || (windows && !voidVulkan && !voidGlCore)) {
	import { openTestDevice, closeTestDevice } from "./drawHelpers";
	import { MeshData, addBox } from "../void3d/meshData";
	import { addMeshData } from "../void3d/draw";
	import { LightKind, LightInstance, addLightNode, collectLights } from "../void3d/scene";
	import { drawShadows } from "../void3d/dirShadowMap";

	test "a shadow layer that sees one of two equal casters draws the one, and the other layer the other" {
		openTestDevice();
		defer closeTestDevice();
		const context: DrawContext = sharedContext();
		let box: MeshData = MeshData.empty();
		assert addBox(box, {
			base: vec3(0.0, -0.5, 0.0), size: vec3(1.0, 1.0, 1.0), yaw: 0.0, tilt: 0.0,
			color: { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 },
		}).ok;
		const mesh = addMeshData(context, box);
		if (!mesh.ok) { unreachable; }
		const scene: Scene3D = Scene3D.create(context);
		for (const x of [-5.0, 5.0]) {
			const placed = { ...Transform3D.identity(), position: vec3(x as float32, 0.0, 0.0) };
			assert addMeshNode(scene, scene.rootId(), placed, mesh.value,
				{ store: context.serial, index: 0, generation: 1 }).ok;
		}
		const lamp: LightInstance = {
			kind: LightKind.Point, color: vec3(1.0, 1.0, 1.0), radius: 20.0, power: 1.0, priority: 0,
			shadows: true,
		};
		const _lamp: NodeId3D = addLightNode(scene, scene.rootId(), Transform3D.identity(), lamp);
		let items: Vec<DrawItem> = [];
		let lights: Vec<float32> = [];
		assert refresh(scene, items) == 2 && collectLights(scene, lights).ok;
		const cube: Result<DirShadowMap, ShadowError> = DirShadowMap.createCube(context, 64);
		if (!cube.ok) { unreachable; }
		assert cube.value.castsAll(items).ok;
		assert drawShadows(cube.value, items, [], lights) == 2;
	}
}
