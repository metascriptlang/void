import "../../src/test/everyRow";
import { loadGltf, loadGlb } from "../../src/void3d/gltf";

const loaded = loadGltf(
	'{"asset":{"version":"2.0"},"scenes":[{"nodes":[]}],"nodes":[],"meshes":[],"accessors":[],"bufferViews":[],"buffers":[]}',
	[],
);
console.log(loaded.ok);
console.log(loadGlb([]).ok);
