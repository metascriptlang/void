// The materials the KHR_materials extensions describe, drawn by physicalShader.ms on the stock rows
// of a pbr surface with a normal map and a second uv set. An app that never calls
// usePhysicalMaterials carries none of this.

import { Node, NodeKind, createNodeAt, stringValue } from "std/meta";
import { glslIr, glslLinkedIr } from "../shader/emit";
import { textNode } from "../shader/nodes";
import { SegmentModule, shaderBuild } from "../shader/program";
import { AppMaterialFamily, appMaterialFamily, rowStages } from "./appMaterialFamily";
import { turnPhysical } from "./gltfPhysical";
import { drawPhysicalWith } from "./gltfScene.ms";
import { writePhysicalParams } from "./physicalBlock";
import { PHYSICAL_UNIFORM_SLOT } from "./physicalParams";
import { copyScenes, holdSceneCopy } from "./sceneCopy";
import { physicalFs, physicalShadowFs, physicalVs } from "./physicalShader";

// Call before the first load with GltfMaterialImport.Pbr: a material a stock key cannot draw whole
// is then drawn as three.js draws a MeshPhysicalMaterial.
export function usePhysicalMaterials(): void {
	turnPhysical(true);
	copyScenes();
	drawPhysicalWith({
		family: physicalFamily, write: writePhysicalParams, holdScene: holdSceneCopy,
	});
}

struct PhysicalRow {
	name: string;
	module: SegmentModule;
}

// Each named row of programKeys.txt drawn with the two stage texts, linked on that row's own features.
macro physicalRows(names: Node, vertex: Node, fragment: Node): Node {
	const vertexText: string = stringValue(vertex);
	const fragmentText: string = stringValue(fragment);
	const rows: Node[] = [];
	for (const name of names.elements) {
		const stages = rowStages(stringValue(name));
		if (!stages.ok) { error(stages.error, name); }
		const label: Node = textNode("physical." + stringValue(name), name);
		const features: Node = textNode(stages.value.features.join(":"), name);
		const vertexNode: Node = textNode(vertexText, name);
		const fragmentNode: Node = textNode(fragmentText, name);
		rows.push(quote {
			({
				name: ${name},
				module: shaderBuild(${label}, ${vertexNode}, ${fragmentNode}, "", "segmentModule",
					[], ${features}),
			})
		});
	}
	return createNodeAt(NodeKind.ArrayLiteral, { elements: rows }, names.location);
}

const SURFACES: PhysicalRow[] = physicalRows([
	"litTexturedPbrMapsNormalMapUvB",
	"litTexturedPbrMapsNormalMapShadowedUvB",
	"litTexturedPbrMapsNormalMapCutoutUvB",
	"litTexturedPbrMapsNormalMapCutoutShadowedUvB",
	"litTexturedPbrMapsNormalMapShadowedUvBPcf5",
	"litTexturedPbrMapsNormalMapCutoutShadowedUvBPcf5",
	"skinLitTexturedPbrMapsNormalMapUvB",
	"skinLitTexturedPbrMapsNormalMapShadowedUvB",
	"skinLitTexturedPbrMapsNormalMapCutoutUvB",
	"skinLitTexturedPbrMapsNormalMapCutoutShadowedUvB",
	"skinLitTexturedPbrMapsNormalMapShadowedUvBPcf5",
	"skinLitTexturedPbrMapsNormalMapCutoutShadowedUvBPcf5",
], glslIr(physicalVs), glslLinkedIr(physicalFs, physicalVs));
const CASTERS: PhysicalRow[] = physicalRows([
	"shadowLitTexturedNormalMapUvB",
	"shadowLitTexturedPbrNormalMapCutoutUvB",
	"skinShadowLitTexturedNormalMapUvB",
	"skinShadowLitTexturedPbrNormalMapCutoutUvB",
], glslIr(physicalVs), glslLinkedIr(physicalShadowFs, physicalVs));

// Where physicalFs reads maps 2 to 7, by shader3d.ms LitBindings; a caster reads none of them.
const MAP_VIEWS: Vec<int32> = [1, 2, 3, 5, 14, 15];
const MAP_SAMPLERS: Vec<int32> = [1, 7, 8, 9, 10, 11];
const NO_MAPS: Vec<int32> = [-1, -1, -1, -1, -1, -1];

let made: AppMaterialFamily | null = null;

function physicalFamily(): AppMaterialFamily {
	const known: AppMaterialFamily | null = made;
	if (known !== null) { return known; }
	let names: string[] = [];
	let modules: SegmentModule[] = [];
	for (const row of SURFACES) {
		names.push(row.name);
		modules.push({ ...row.module, views: MAP_VIEWS, samplers: MAP_SAMPLERS });
	}
	for (const row of CASTERS) {
		names.push(row.name);
		modules.push({ ...row.module, views: NO_MAPS, samplers: NO_MAPS });
	}
	const family: AppMaterialFamily = appMaterialFamily("physical", names, modules);
	if (family.blockSlot() != PHYSICAL_UNIFORM_SLOT) { unreachable; }
	made = family;
	return family;
}
