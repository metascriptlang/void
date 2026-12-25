// The kept rows on the GPU (residentRows.ms) against the cull rows they copy, read back on the
// dummy device after sparse, idle, whole and grown uploads, and a frame of a scene without rows.

import { translation, rotationY } from "../math/math3d";
import { DrawContext, DrawItem, MESH_INSTANCE_STRIDE } from "../void3d/draw";
import { MeshData } from "../void3d/meshData";
import { ItemCulls, writeItemCull } from "../void3d/itemCull";
import { ResidentRows, uploadResidentRows } from "../void3d/residentRows";
import { BufferId } from "../gpu/handles";

when (voidDummy) {
	import {
		DOOR_BUFFER_STORAGE, doorMakeBufferOf, doorReadBuffer, doorSetup, doorShutdown,
	} from "../gpu/doorGpu.ms";
	import { destroyBuffer } from "../gpu/draw";
	import { LIGHT_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH } from "../void3d/gpu3d";
	import { Scene3D, refresh } from "../void3d/scene";
	import { FORWARD_UNIFORM_LENGTH, ForwardRenderer, prepareFrame } from "../void3d/forwardRenderer";

	const ROW_BYTES: int32 = MESH_INSTANCE_STRIDE * 4;

	function itemAt(seed: int32): DrawItem {
		return {
			mesh: { store: 1, index: 0, generation: 1 },
			material: { store: 1, index: 0, generation: 1 },
			world: rotationY((seed % 13) as float32 * 0.3) *
				translation(seed as float32, (seed % 7) as float32, -(seed % 11) as float32),
			order: 0, skin: null, skinGeometry: null, skinPalette: 0, range: null, instances: null,
		};
	}

	// The buffer's first rows, byte for byte, are the cull rows' world rows.
	function keptMatches(resident: ResidentRows, culls: ItemCulls): boolean {
		const count: int32 = culls.rows.length as int32;
		let kept: Vec<uint8> = new Array(resident.capacity * ROW_BYTES);
		if (doorReadBuffer(resident.buffer, kept) != 1) { return false; }
		const reference: BufferId =
			doorMakeBufferOf(DOOR_BUFFER_STORAGE, culls.worldRows[0..count * MESH_INSTANCE_STRIDE]);
		let expected: Vec<uint8> = new Array(count * ROW_BYTES);
		const read: int32 = doorReadBuffer(reference, expected);
		destroyBuffer(reference);
		if (read != 1) { return false; }
		for (let i = 0; i < count * ROW_BYTES; i++) {
			if (kept[i] != expected[i]) { return false; }
		}
		return true;
	}

	test "the kept rows on the GPU follow the cull rows through sparse, whole and grown uploads" {
		doorSetup(null, null, 2, 0, 1);
		const meshes: Vec<MeshData> = [];
		let culls: ItemCulls = ItemCulls.create();
		for (let i = 0; i < 3000; i++) { culls.writeItemCull(i, itemAt(i), meshes); }
		let resident: ResidentRows = ResidentRows.empty();
		assert uploadResidentRows(resident, culls) == (3000 * ROW_BYTES) as int64;
		assert keptMatches(resident, culls);
		const moved: Vec<int32> = [10, 11, 12, 900, 2999, 11];
		for (const slot of moved) { culls.writeItemCull(slot, itemAt(slot + 5000), meshes); }
		assert uploadResidentRows(resident, culls) == (5 * ROW_BYTES) as int64;
		assert keptMatches(resident, culls);
		assert uploadResidentRows(resident, culls) == 0;
		for (let i = 0; i < 600; i++) {
			culls.writeItemCull(i * 5, itemAt(i * 5 + 9000), meshes);
		}
		assert uploadResidentRows(resident, culls) == (3000 * ROW_BYTES) as int64;
		assert keptMatches(resident, culls);
		for (let i = 3000; i < 5000; i++) { culls.writeItemCull(i, itemAt(i), meshes); }
		assert uploadResidentRows(resident, culls) == (5000 * ROW_BYTES) as int64;
		assert resident.capacity >= 5000;
		assert keptMatches(resident, culls);
		doorShutdown();
	}

	test "a scene with no items prepares and draws with its rows given" {
		doorSetup(null, null, 2, 0, 1);
		const context = DrawContext.withGrowingUniforms(FORWARD_UNIFORM_LENGTH);
		const scene = Scene3D.create(context);
		const made = ForwardRenderer.create(context, { x: 0.0, y: 0.0, z: 0.0, w: 1.0 });
		if (!made.ok) { console.error("create: " + made.error.toString()); unreachable; }
		let items: Vec<DrawItem> = [];
		assert refresh(scene, items) == 0;
		const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
		const drawn = prepareFrame(made.value, items, camera, lights, 64, 64, scene.itemCulls);
		assert drawn.ok && drawn.value == 0;
		doorShutdown();
	}
}
