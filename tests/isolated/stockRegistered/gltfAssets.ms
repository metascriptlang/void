// A build of its own (`msc build isolated`), as check.ms: nothing else here registers a row.

import { doorSetup } from "../../../src/gpu/doorGpu";
import { loadGltf } from "../../../src/void3d/gltf";
import {
	addGltfAssets, addRegisteredGltfAssets, closeGltfAssets, GltfMaterialSetup,
} from "../../../src/void3d/gltfScene";
import { DrawContext } from "../../../src/void3d/draw";
import { gltfUnbuiltRow } from "../../../src/void3d/gltfRows";
import { RenderState } from "../../../src/gpu/state";

when (voidDummy) {
	doorSetup(null, null, 2, 0, 1);
}

const SETUP: GltfMaterialSetup = {
	pass: RenderState.defaults(), block: [0.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0],
};

test "addGltfAssets brings the rows of a model the build never read" {
	const loaded = loadGltf('{"asset":{"version":"2.0"},"scenes":[{"nodes":[0]}],"nodes":[{"name":"a"}],' +
		'"materials":[{"alphaMode":"MASK"}],"meshes":[],"accessors":[],"bufferViews":[],"buffers":[]}', []);
	assert loaded.ok;
	if (!loaded.ok) { return; }
	const context: DrawContext = DrawContext.withUniformCapacity(4096);
	when (!voidCpu) {
		const kept = addRegisteredGltfAssets(context, loaded.value, SETUP);
		assert kept.ok && gltfUnbuiltRow(loaded.value) !== "";
		if (kept.ok) { let held = kept.value; closeGltfAssets(held); }
	}
	const added = addGltfAssets(context, loaded.value, SETUP);
	assert added.ok && gltfUnbuiltRow(loaded.value) === "";
	if (added.ok) { let held = added.value; closeGltfAssets(held); }
}
