// A build of its own (`msc build isolated`): the other test binaries register every stock row, which leaves nothing to miss.

import { doorSetup } from "../../../src/gpu/doorGpu";
import { loadGltf } from "../../../src/void3d/gltf";
import { gltfProgramOf } from "../../../src/void3d/gltfScene";
import { gltfUnbuiltRow } from "../../../src/void3d/gltfRows";
import { stockRowRegistered } from "../../../src/void3d/gpu3d/programs";
import { registerStockGroup } from "../../../src/void3d/stockRows";

when (voidDummy) {
	doorSetup(null, null, 2, 0, 1);
}

test "a model's material names the row the build does not hold until it is registered" {
	const loaded = loadGltf('{"asset":{"version":"2.0"},"scenes":[{"nodes":[0]}],"nodes":[{"name":"a"}],"materials":[{"alphaMode":"MASK"}],' +
		'"meshes":[],"accessors":[],"bufferViews":[],"buffers":[]}', []);
	assert loaded.ok;
	if (!loaded.ok) { return; }
	const key = gltfProgramOf(loaded.value.materials[0]);
	when (voidCpu) {
		assert stockRowRegistered(key);
	} else {
		assert !stockRowRegistered(key);
		assert gltfUnbuiltRow(loaded.value) !== "";
		registerStockGroup("*", "*", "*");
		assert stockRowRegistered(key);
		assert gltfUnbuiltRow(loaded.value) === "";
	}
}
