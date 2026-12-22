// The physical material family through the door: usePhysicalMaterials, addGltfAssets, a frame in each
// preset and the release of all of it.

import { GltfData, GltfDiagnostic, GltfMaterialImport, loadGltfDetailed } from "../void3d/gltf";
import { turnPhysical } from "../void3d/gltfPhysical";
import { usePhysicalMaterials } from "../void3d/physicalMaterial";
import { GltfParts, QUAD_ATTRIBUTES, quadParts } from "./gltfPartsHelpers";

const GLASS = '{"extensions":{"KHR_materials_transmission":{"transmissionFactor":1.0,"transmissionTexture":{"index":1}},' +
	'"KHR_materials_volume":{"thicknessFactor":0.1}}}';
const COATED = '{"alphaMode":"MASK","pbrMetallicRoughness":{"baseColorTexture":{"index":0}},' +
	'"extensions":{"KHR_materials_clearcoat":{"clearcoatFactor":1.0}}}';

function document(): Result<GltfData, GltfDiagnostic> {
	usePhysicalMaterials();
	defer turnPhysical(false);
	const parts: GltfParts = quadParts();
	const textures: string = parts.textures(2);
	const quad = (material: int32): string => `{"primitives":[{${QUAD_ATTRIBUTES},"material":${material}}]}`;
	return loadGltfDetailed(parts.document(`${textures},"materials":[${COATED},${GLASS},{}],` +
		`"meshes":[${quad(0)},${quad(1)},${quad(2)}],"nodes":[{"mesh":0},{"mesh":1},{"mesh":2}],"scenes":[{"nodes":[0,1,2]}]`),
		parts.bytes, "glass.gltf", GltfMaterialImport.Pbr);
}

test "usePhysicalMaterials makes the Pbr import read what a stock key cannot draw" {
	const read = document();
	assert read.ok;
	if (!read.ok) { return; }
	const materials = read.value.materials;
	assert materials[0].physical !== null && materials[1].physical !== null && materials[2].physical === null;
}

when (voidDummy) {
	import { RenderState } from "../gpu/state";
	import { doorSetup, doorShutdown } from "../gpu/doorGpu.ms";
	import { Vec4, identity, vec3 } from "../math/math3d";
	import { DirShadowMap, closeDirShadow } from "../void3d/dirShadowMap";
	import { DrawContext, DrawItem, closeContext } from "../void3d/draw";
	import {
		FORWARD_HDR_UNIFORM_LENGTH, ForwardRenderer, closeForward, endPrepared, prepareFrame,
	} from "../void3d/forwardRenderer";
	import { addGltfAssets, closeGltfAssets } from "../void3d/gltfScene";
	import { LIGHT_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH } from "../void3d/gpu3d";
	import { Phase } from "../void3d/material";
	import { attachShadow, setCameraPosition } from "../void3d/renderer";
	import { sceneCopier } from "../void3d/sceneCopyHook";

	test "glass draws after a copy of the scene in both presets, casts, and leaves nothing when closed" {
		doorSetup(null, null, 2, 0, 1);
		defer doorShutdown();
		const read = document();
		assert read.ok;
		if (!read.ok) { return; }
		for (const hdr of [false, true]) {
			const context = DrawContext.withGrowingUniforms(FORWARD_HDR_UNIFORM_LENGTH);
			const made = addGltfAssets(context, read.value,
				{ pass: RenderState.defaults(), block: [0.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0] });
			assert made.ok && made.value.physical.length == 2;
			const clear: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
			const renderer = hdr ? ForwardRenderer.createHdr(context, clear, true) :
				ForwardRenderer.create(context, clear, true);
			const map = DirShadowMap.create(context, 64);
			assert renderer.ok && map.ok;
			if (!made.ok || !renderer.ok || !map.ok) { return; }
			const glass = context.materials[made.value.materials[1].index];
			assert glass.phase == Phase.Alpha && glass.layer == -1 && !glass.pass.blends() && glass.pass.depthWrite;
			attachShadow(renderer.value.core, map.value);
			setCameraPosition(renderer.value.core, vec3(0.0, 0.0, 5.0));
			let items: Vec<DrawItem> = [];
			for (let i = 0; i < 3; i++) {
				items.push({ mesh: made.value.meshes[i], material: made.value.materials[i], world: identity() });
			}
			let camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
			for (const k of [0, 5, 10, 15]) { camera[k] = 1.0; }
			camera[26] = 5.0;
			let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
			for (const k of [5, 7]) { lights[k] = 1.0; }
			for (let frame = 0; frame < 2; frame++) {
				const drawn = prepareFrame(renderer.value, items, camera, lights, 64 + frame * 8, 64);
				if (!drawn.ok) { console.error("prepareFrame: " + drawn.error.toString()); }
				assert drawn.ok && map.value.casterCount == 3;
				endPrepared(renderer.value);
			}
			const copier = sceneCopier();
			assert copier !== null && copier.texture(context) !== null;
			closeForward(renderer.value);
			closeDirShadow(map.value);
			closeGltfAssets(made.value);
			assert copier !== null && copier.texture(context) === null;
			closeContext(context);
		}
	}
}
