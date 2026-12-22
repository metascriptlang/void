// The materials the KHR_materials extensions describe, drawn by physicalShader.ms on the stock rows of
// a pbr surface with a normal map and a second uv set. An app that never calls usePhysicalMaterials
// carries none of this.

import { glslIr, glslLinkedIr } from "../shader/emit";
import { SegmentModule, shaderBuild } from "../shader/program";
import { AppMaterialFamily, appMaterialFamily } from "./appMaterialFamily";
import { turnPhysical } from "./gltfPhysical";
import { drawPhysicalWith } from "./gltfScene.ms";
import { writePhysicalParams } from "./physicalBlock";
import { PHYSICAL_UNIFORM_SLOT } from "./physicalParams";
import { copyScenes, holdSceneCopy } from "./sceneCopy";
import { physicalFs, physicalShadowFs, physicalVs } from "./physicalShader";

// Call before the first load with GltfMaterialImport.Pbr: a material a stock key cannot draw whole is
// then drawn as three.js draws a MeshPhysicalMaterial.
export function usePhysicalMaterials(): void {
	turnPhysical(true);
	copyScenes();
	drawPhysicalWith({ family: physicalFamily, write: writePhysicalParams, holdScene: holdSceneCopy });
}

const ROWS: string[] = [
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
	"shadowLitTexturedNormalMapUvB",
	"shadowLitTexturedPbrNormalMapCutoutUvB",
	"skinShadowLitTexturedNormalMapUvB",
	"skinShadowLitTexturedPbrNormalMapCutoutUvB",
];
const CASTERS_FROM: int32 = 12;

// Where physicalFs reads maps 2 to 7, by shader3d.ms LitBindings.
const MAP_VIEWS: int32[] = [1, 2, 3, 5, 14, 15];
const MAP_SAMPLERS: int32[] = [1, 7, 8, 9, 10, 11];

let made: AppMaterialFamily | null = null;

function physicalFamily(): AppMaterialFamily {
	const known: AppMaterialFamily | null = made;
	if (known !== null) { return known; }
	let modules: SegmentModule[] = [
		row0, row1, row2, row3, row4, row5, row6, row7,
		row8, row9, row10, row11, row12, row13, row14, row15,
	];
	for (let k = 0; k < modules.length; k++) {
		modules[k].views = [];
		modules[k].samplers = [];
		for (let map = 0; map < MAP_VIEWS.length; map++) {
			modules[k].views.push(k < CASTERS_FROM ? MAP_VIEWS[map] : -1);
			modules[k].samplers.push(k < CASTERS_FROM ? MAP_SAMPLERS[map] : -1);
		}
	}
	const family: AppMaterialFamily = appMaterialFamily("physical", ROWS, modules);
	if (family.blockSlot() != PHYSICAL_UNIFORM_SLOT) { unreachable; }
	made = family;
	return family;
}

const row0 = shaderBuild("physical.litTexturedPbrMapsNormalMapUvB", glslIr(physicalVs),
	glslLinkedIr(physicalFs, physicalVs), "", "segmentModule", [],
	"PBR:PBR_MAPS:NORMAL_MAP:OCCLUSION_UV_B");
const row1 = shaderBuild("physical.litTexturedPbrMapsNormalMapShadowedUvB", glslIr(physicalVs),
	glslLinkedIr(physicalFs, physicalVs), "", "segmentModule", [],
	"PBR:PBR_MAPS:NORMAL_MAP:SHADOWED:OCCLUSION_UV_B");
const row2 = shaderBuild("physical.litTexturedPbrMapsNormalMapCutoutUvB", glslIr(physicalVs),
	glslLinkedIr(physicalFs, physicalVs), "", "segmentModule", [],
	"PBR:PBR_MAPS:NORMAL_MAP:CUTOUT:OCCLUSION_UV_B");
const row3 = shaderBuild("physical.litTexturedPbrMapsNormalMapCutoutShadowedUvB", glslIr(physicalVs),
	glslLinkedIr(physicalFs, physicalVs), "", "segmentModule", [],
	"PBR:PBR_MAPS:NORMAL_MAP:CUTOUT:SHADOWED:OCCLUSION_UV_B");
const row4 = shaderBuild("physical.litTexturedPbrMapsNormalMapShadowedUvBPcf5", glslIr(physicalVs),
	glslLinkedIr(physicalFs, physicalVs), "", "segmentModule", [],
	"PBR:PBR_MAPS:NORMAL_MAP:SHADOWED:SHADOW_PCF5:OCCLUSION_UV_B");
const row5 = shaderBuild("physical.litTexturedPbrMapsNormalMapCutoutShadowedUvBPcf5", glslIr(physicalVs),
	glslLinkedIr(physicalFs, physicalVs), "", "segmentModule", [],
	"PBR:PBR_MAPS:NORMAL_MAP:CUTOUT:SHADOWED:SHADOW_PCF5:OCCLUSION_UV_B");
const row6 = shaderBuild("physical.skinLitTexturedPbrMapsNormalMapUvB", glslIr(physicalVs),
	glslLinkedIr(physicalFs, physicalVs), "", "segmentModule", [],
	"PBR:PBR_MAPS:NORMAL_MAP:SKINNED:OCCLUSION_UV_B");
const row7 = shaderBuild("physical.skinLitTexturedPbrMapsNormalMapShadowedUvB", glslIr(physicalVs),
	glslLinkedIr(physicalFs, physicalVs), "", "segmentModule", [],
	"PBR:PBR_MAPS:NORMAL_MAP:SHADOWED:SKINNED:OCCLUSION_UV_B");
const row8 = shaderBuild("physical.skinLitTexturedPbrMapsNormalMapCutoutUvB", glslIr(physicalVs),
	glslLinkedIr(physicalFs, physicalVs), "", "segmentModule", [],
	"PBR:PBR_MAPS:NORMAL_MAP:CUTOUT:SKINNED:OCCLUSION_UV_B");
const row9 = shaderBuild("physical.skinLitTexturedPbrMapsNormalMapCutoutShadowedUvB", glslIr(physicalVs),
	glslLinkedIr(physicalFs, physicalVs), "", "segmentModule", [],
	"PBR:PBR_MAPS:NORMAL_MAP:CUTOUT:SHADOWED:SKINNED:OCCLUSION_UV_B");
const row10 = shaderBuild("physical.skinLitTexturedPbrMapsNormalMapShadowedUvBPcf5", glslIr(physicalVs),
	glslLinkedIr(physicalFs, physicalVs), "", "segmentModule", [],
	"PBR:PBR_MAPS:NORMAL_MAP:SHADOWED:SHADOW_PCF5:SKINNED:OCCLUSION_UV_B");
const row11 = shaderBuild("physical.skinLitTexturedPbrMapsNormalMapCutoutShadowedUvBPcf5", glslIr(physicalVs),
	glslLinkedIr(physicalFs, physicalVs), "", "segmentModule", [],
	"PBR:PBR_MAPS:NORMAL_MAP:CUTOUT:SHADOWED:SHADOW_PCF5:SKINNED:OCCLUSION_UV_B");
const row12 = shaderBuild("physical.shadowLitTexturedNormalMapUvB", glslIr(physicalVs),
	glslLinkedIr(physicalShadowFs, physicalVs), "", "segmentModule", [],
	"NORMAL_MAP:OCCLUSION_UV_B");
const row13 = shaderBuild("physical.shadowLitTexturedPbrNormalMapCutoutUvB", glslIr(physicalVs),
	glslLinkedIr(physicalShadowFs, physicalVs), "", "segmentModule", [],
	"PBR:NORMAL_MAP:CUTOUT:OCCLUSION_UV_B");
const row14 = shaderBuild("physical.skinShadowLitTexturedNormalMapUvB", glslIr(physicalVs),
	glslLinkedIr(physicalShadowFs, physicalVs), "", "segmentModule", [],
	"NORMAL_MAP:SKINNED:OCCLUSION_UV_B");
const row15 = shaderBuild("physical.skinShadowLitTexturedPbrNormalMapCutoutUvB", glslIr(physicalVs),
	glslLinkedIr(physicalShadowFs, physicalVs), "", "segmentModule", [],
	"PBR:NORMAL_MAP:CUTOUT:SKINNED:OCCLUSION_UV_B");
