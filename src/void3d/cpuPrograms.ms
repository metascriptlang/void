// void3d's programs in a CPU build (-d:voidCpu). The rows of programKeys.txt that share two stages are
// one GPUCpuTable, whose program asks a row's features while it runs: a function for each of the
// 1,700 rows would be all the time a build takes.
import { glslIr, glslLinkedIr, glslSegmentIr } from "../shader/emit";
import { cpuTable } from "../shader/program/cpuModule";
import { GPUCpuTable, GPUShaderModuleDescriptor } from "../webgpu/types.ms";
import { gpu3dShaderModuleReflection } from "./programModules/wgslReflection.ms";
import { ProgramRow, programRow } from "./programRow";
import { stop } from "./stop";
import {
	bloomDownsampleFirstFs,
	bloomDownsampleFs,
	bloomUpsampleFs,
	colorMatrixFs,
	fullscreenVs,
	fxaaFs,
	outlineMaskFs,
	outlineMixFs,
	outlineWidthFs,
	blurFs as postBlurFs,
	saoFs,
	saoVs,
	toneMapFs,
} from "./post3d";
import {
	blitFs,
	pixelArtBillboardFs,
	pixelArtBillboardVs,
	pixelArtLitFs,
	pixelArtLitTexturedFs,
	pixelArtLitTexturedVs,
	pixelArtLitVs,
	pixelArtParticleFs,
	pixelArtParticleVs,
	pixelArtUnlitTexturedFs,
	pixelArtUnlitTexturedVs,
	postFs,
} from "./pixelArt3d";
import {
	billboardFs,
	billboardVs,
	copyFs,
	decalFs,
	decalVs,
	dissolveDiscard,
	dissolveEdge,
	emissive,
	flipbookFrames,
	lineFs,
	lineVs,
	litFs,
	litResidentVs,
	litTexturedFs,
	litTexturedVs,
	litVs,
	outlineFs,
	outlineVs,
	particleFs,
	particleVisualPixelArtVs,
	particleVisualVs,
	particleVs,
	shadowLitFs,
	shadowLitTexturedFs,
	shadowUnlitTexturedFs,
	softParticleFs,
	softParticleVs,
	unlitTexturedFs,
	unlitTexturedVs,
	uvColorKey,
	uvDistanceFade,
	uvFlipbook,
	uvSinus,
} from "./shader3d";

function litTable(): GPUCpuTable {
	return cpuTable(
		"lit",
		glslIr(litVs),
		glslLinkedIr(litFs, litVs),
		[
			"CUTOUT",
			"SHADOWED",
			"NORMAL_MRT",
			"SKINNED",
			"PBR",
			"COLOR_TRANSFORM",
			"CUBE_MAP",
			"CUBE_REFLECTION",
			"SHADOW_PCF5",
			"FORWARD_SPECULAR",
			"JOINT_STORAGE",
			"MORPHED",
		],
		[],
	);
}

function particleTable(): GPUCpuTable {
	return cpuTable(
		"particle",
		glslIr(particleVs),
		glslLinkedIr(particleFs, particleVs),
		["CUTOUT"],
		[],
	);
}

function billboardTable(): GPUCpuTable {
	return cpuTable(
		"billboard",
		glslIr(billboardVs),
		glslLinkedIr(billboardFs, billboardVs),
		["PREMULTIPLIED", "CUTOUT"],
		[],
	);
}

function particleVisualTable(): GPUCpuTable {
	return cpuTable(
		"particleVisual",
		glslIr(particleVisualVs),
		glslLinkedIr(billboardFs, particleVisualVs),
		["PREMULTIPLIED", "CUTOUT"],
		[],
	);
}

function pixelArtParticleVisualTable(): GPUCpuTable {
	return cpuTable(
		"pixelArtParticleVisual",
		glslIr(particleVisualPixelArtVs),
		glslLinkedIr(pixelArtBillboardFs, particleVisualPixelArtVs),
		["PREMULTIPLIED", "CUTOUT"],
		[],
	);
}

function copyTable(): GPUCpuTable {
	return cpuTable("copy", glslIr(fullscreenVs), glslIr(copyFs), [], []);
}

function pixelArtLitTable(): GPUCpuTable {
	return cpuTable(
		"pixelArtLit",
		glslIr(pixelArtLitVs),
		glslLinkedIr(pixelArtLitFs, pixelArtLitVs),
		[
			"CUTOUT",
			"SHADOWED",
			"SKINNED",
			"COLOR_TRANSFORM",
			"CUBE_MAP",
			"CUBE_REFLECTION",
			"SHADOW_PCF5",
			"FORWARD_SPECULAR",
			"JOINT_STORAGE",
			"MORPHED",
		],
		[],
	);
}

function pixelArtParticleTable(): GPUCpuTable {
	return cpuTable(
		"pixelArtParticle",
		glslIr(pixelArtParticleVs),
		glslLinkedIr(pixelArtParticleFs, pixelArtParticleVs),
		["CUTOUT"],
		[],
	);
}

function pixelArtBillboardTable(): GPUCpuTable {
	return cpuTable(
		"pixelArtBillboard",
		glslIr(pixelArtBillboardVs),
		glslLinkedIr(pixelArtBillboardFs, pixelArtBillboardVs),
		["PREMULTIPLIED", "CUTOUT"],
		[],
	);
}

function pixelArtPostTable(): GPUCpuTable {
	return cpuTable("pixelArtPost", glslIr(fullscreenVs), glslIr(postFs), [], []);
}

function pixelArtBlitTable(): GPUCpuTable {
	return cpuTable("pixelArtBlit", glslIr(fullscreenVs), glslIr(blitFs), [], []);
}

function litTexturedTable(): GPUCpuTable {
	return cpuTable(
		"litTextured",
		glslIr(litTexturedVs),
		glslLinkedIr(litTexturedFs, litTexturedVs),
		[
			"PREMULTIPLIED",
			"CUTOUT",
			"SHADOWED",
			"UV_TRANSFORM",
			"BACK_TEXTURE",
			"DISSOLVE",
			"EMISSIVE",
			"NORMAL_MAP",
			"NORMAL_MRT",
			"SKINNED",
			"PBR",
			"PBR_MAPS",
			"OCCLUSION_UV_B",
			"PARALLAX",
			"COLOR_TRANSFORM",
			"CUBE_MAP",
			"CUBE_REFLECTION",
			"SHADOW_PCF5",
			"LOD_BIAS",
			"SPECULAR_TEXTURE",
			"FORWARD_SPECULAR",
			"JOINT_STORAGE",
			"MORPHED",
		],
		[
			glslSegmentIr(uvSinus),
			"UV_TRANSFORM",
			glslSegmentIr(flipbookFrames),
			"UV_TRANSFORM",
			glslSegmentIr(uvFlipbook),
			"UV_TRANSFORM",
			glslSegmentIr(uvColorKey),
			"UV_TRANSFORM",
			glslSegmentIr(dissolveDiscard),
			"DISSOLVE",
			glslSegmentIr(emissive),
			"EMISSIVE",
			glslSegmentIr(dissolveEdge),
			"DISSOLVE",
			glslSegmentIr(uvDistanceFade),
			"UV_TRANSFORM",
		],
	);
}

function pixelArtLitTexturedTable(): GPUCpuTable {
	return cpuTable(
		"pixelArtLitTextured",
		glslIr(pixelArtLitTexturedVs),
		glslLinkedIr(pixelArtLitTexturedFs, pixelArtLitTexturedVs),
		[
			"PREMULTIPLIED",
			"CUTOUT",
			"SHADOWED",
			"UV_TRANSFORM",
			"BACK_TEXTURE",
			"DISSOLVE",
			"EMISSIVE",
			"NORMAL_MAP",
			"SKINNED",
			"COLOR_TRANSFORM",
			"CUBE_MAP",
			"CUBE_REFLECTION",
			"SHADOW_PCF5",
			"FORWARD_SPECULAR",
			"JOINT_STORAGE",
			"MORPHED",
		],
		[],
	);
}

function unlitTexturedTable(): GPUCpuTable {
	return cpuTable(
		"unlitTextured",
		glslIr(unlitTexturedVs),
		glslLinkedIr(unlitTexturedFs, unlitTexturedVs),
		[
			"PREMULTIPLIED",
			"CUTOUT",
			"UV_TRANSFORM",
			"BACK_TEXTURE",
			"DISSOLVE",
			"NORMAL_MRT",
			"SKINNED",
			"COLOR_TRANSFORM",
			"CUBE_MAP",
			"CUBE_REFLECTION",
			"SHADOWED",
			"SHADOW_PCF5",
			"LOD_BIAS",
			"JOINT_STORAGE",
			"MORPHED",
		],
		[],
	);
}

function pixelArtUnlitTexturedTable(): GPUCpuTable {
	return cpuTable(
		"pixelArtUnlitTextured",
		glslIr(pixelArtUnlitTexturedVs),
		glslLinkedIr(pixelArtUnlitTexturedFs, pixelArtUnlitTexturedVs),
		[
			"PREMULTIPLIED",
			"CUTOUT",
			"UV_TRANSFORM",
			"BACK_TEXTURE",
			"DISSOLVE",
			"SKINNED",
			"COLOR_TRANSFORM",
			"CUBE_MAP",
			"CUBE_REFLECTION",
			"SHADOWED",
			"SHADOW_PCF5",
			"JOINT_STORAGE",
			"MORPHED",
		],
		[],
	);
}

function shadowLitTable(): GPUCpuTable {
	return cpuTable(
		"shadowLit",
		glslIr(litVs),
		glslLinkedIr(shadowLitFs, litVs),
		["CUTOUT", "SKINNED", "JOINT_STORAGE", "MORPHED"],
		[],
	);
}

function shadowLitTexturedTable(): GPUCpuTable {
	return cpuTable(
		"shadowLitTextured",
		glslIr(litTexturedVs),
		glslLinkedIr(shadowLitTexturedFs, litTexturedVs),
		[
			"CUTOUT",
			"DISSOLVE",
			"NORMAL_MAP",
			"SKINNED",
			"JOINT_STORAGE",
			"UV_TRANSFORM",
			"OCCLUSION_UV_B",
			"PBR",
			"MORPHED",
		],
		[
			glslSegmentIr(uvSinus),
			"UV_TRANSFORM",
			glslSegmentIr(flipbookFrames),
			"UV_TRANSFORM",
			glslSegmentIr(uvFlipbook),
			"UV_TRANSFORM",
			glslSegmentIr(uvColorKey),
			"UV_TRANSFORM",
			glslSegmentIr(dissolveDiscard),
			"DISSOLVE",
		],
	);
}

function shadowUnlitTexturedTable(): GPUCpuTable {
	return cpuTable(
		"shadowUnlitTextured",
		glslIr(unlitTexturedVs),
		glslLinkedIr(shadowUnlitTexturedFs, unlitTexturedVs),
		["CUTOUT", "DISSOLVE", "SKINNED", "UV_TRANSFORM", "JOINT_STORAGE", "MORPHED"],
		[],
	);
}

function toneMapTable(): GPUCpuTable {
	return cpuTable("toneMap", glslIr(fullscreenVs), glslIr(toneMapFs), [], []);
}

function bloomDownsampleFirstTable(): GPUCpuTable {
	return cpuTable(
		"bloomDownsampleFirst",
		glslIr(fullscreenVs),
		glslIr(bloomDownsampleFirstFs),
		[],
		[],
	);
}

function bloomDownsampleTable(): GPUCpuTable {
	return cpuTable("bloomDownsample", glslIr(fullscreenVs), glslIr(bloomDownsampleFs), [], []);
}

function bloomUpsampleTable(): GPUCpuTable {
	return cpuTable("bloomUpsample", glslIr(fullscreenVs), glslIr(bloomUpsampleFs), [], []);
}

function outlineMaskTable(): GPUCpuTable {
	return cpuTable("outlineMask", glslIr(fullscreenVs), glslIr(outlineMaskFs), [], []);
}

function outlineMixTable(): GPUCpuTable {
	return cpuTable("outlineMix", glslIr(fullscreenVs), glslIr(outlineMixFs), [], []);
}

function outlineWidthTable(): GPUCpuTable {
	return cpuTable("outlineWidth", glslIr(fullscreenVs), glslIr(outlineWidthFs), [], []);
}

function decalTable(): GPUCpuTable {
	return cpuTable("decal", glslIr(decalVs), glslLinkedIr(decalFs, decalVs), [], []);
}

function saoTable(): GPUCpuTable {
	return cpuTable("sao", glslIr(saoVs), glslLinkedIr(saoFs, saoVs), [], []);
}

function blurTable(): GPUCpuTable {
	return cpuTable("blur", glslIr(fullscreenVs), glslIr(postBlurFs), [], []);
}

function lineTable(): GPUCpuTable {
	return cpuTable("line", glslIr(lineVs), glslLinkedIr(lineFs, lineVs), [], []);
}

function fxaaTable(): GPUCpuTable {
	return cpuTable("fxaa", glslIr(fullscreenVs), glslIr(fxaaFs), [], []);
}

function colorMatrixTable(): GPUCpuTable {
	return cpuTable("colorMatrix", glslIr(fullscreenVs), glslIr(colorMatrixFs), [], []);
}

function outlineTable(): GPUCpuTable {
	return cpuTable(
		"outline",
		glslIr(outlineVs),
		glslLinkedIr(outlineFs, outlineVs),
		["SKINNED", "JOINT_STORAGE", "MORPHED"],
		[],
	);
}

function litResidentTable(): GPUCpuTable {
	return cpuTable(
		"litResident",
		glslIr(litResidentVs),
		glslLinkedIr(litFs, litResidentVs),
		["CUTOUT", "SHADOWED", "PBR", "SHADOW_PCF5"],
		[],
	);
}

function softParticleTable(): GPUCpuTable {
	return cpuTable(
		"softParticle",
		glslIr(softParticleVs),
		glslLinkedIr(softParticleFs, softParticleVs),
		["PREMULTIPLIED"],
		[],
	);
}

function tableOf(row: ProgramRow): GPUCpuTable {
	const stages = `${row.source} ${row.vertex} ${row.fragment}`;
	return match (stages) {
		"CORE litVs litFs" => litTable(),
		"CORE particleVs particleFs" => particleTable(),
		"CORE billboardVs billboardFs" => billboardTable(),
		"CORE particleVisualVs billboardFs" => particleVisualTable(),
		"PIXEL_ART particleVisualPixelArtVs billboardFs" => pixelArtParticleVisualTable(),
		"CORE fullscreenVs copyFs" => copyTable(),
		"PIXEL_ART litVs litFs" => pixelArtLitTable(),
		"PIXEL_ART particleVs particleFs" => pixelArtParticleTable(),
		"PIXEL_ART billboardVs billboardFs" => pixelArtBillboardTable(),
		"PIXEL_ART fullscreenVs postFs" => pixelArtPostTable(),
		"PIXEL_ART fullscreenVs blitFs" => pixelArtBlitTable(),
		"CORE litTexturedVs litTexturedFs" => litTexturedTable(),
		"PIXEL_ART litTexturedVs litTexturedFs" => pixelArtLitTexturedTable(),
		"CORE unlitTexturedVs unlitTexturedFs" => unlitTexturedTable(),
		"PIXEL_ART unlitTexturedVs unlitTexturedFs" => pixelArtUnlitTexturedTable(),
		"CORE litVs shadowLitFs" => shadowLitTable(),
		"CORE litTexturedVs shadowLitTexturedFs" => shadowLitTexturedTable(),
		"CORE unlitTexturedVs shadowUnlitTexturedFs" => shadowUnlitTexturedTable(),
		"CORE fullscreenVs toneMapFs" => toneMapTable(),
		"CORE fullscreenVs bloomDownsampleFirstFs" => bloomDownsampleFirstTable(),
		"CORE fullscreenVs bloomDownsampleFs" => bloomDownsampleTable(),
		"CORE fullscreenVs bloomUpsampleFs" => bloomUpsampleTable(),
		"CORE fullscreenVs outlineMaskFs" => outlineMaskTable(),
		"CORE fullscreenVs outlineMixFs" => outlineMixTable(),
		"CORE fullscreenVs outlineWidthFs" => outlineWidthTable(),
		"CORE decalVs decalFs" => decalTable(),
		"CORE saoVs saoFs" => saoTable(),
		"CORE fullscreenVs blurFs" => blurTable(),
		"CORE lineVs lineFs" => lineTable(),
		"CORE fullscreenVs fxaaFs" => fxaaTable(),
		"CORE fullscreenVs colorMatrixFs" => colorMatrixTable(),
		"CORE outlineVs outlineFs" => outlineTable(),
		"CORE litResidentVs litResidentFs" => litResidentTable(),
		"CORE softParticleVs softParticleFs" => softParticleTable(),
		_ => stop(
			`program ${row.name}, whose stages ${stages} a CPU build (-d:voidCpu) does not hold`,
		),
	};
}

// Location k of a row is the k-th input its features declare.
function inputsOf(table: GPUCpuTable, on: Readonly<Span<float32>>): Vec<int32> {
	let inputs: Vec<int32> = [];
	for (let i = 0; i < table.gates.length; i++) {
		if (table.gates[i] < 0 || on[table.gates[i]] > 0.0) {
			inputs.push(i as int32);
		}
	}
	return inputs;
}

export function gpu3dShaderModule(index: int32): GPUShaderModuleDescriptor {
	const row = programRow(index);
	if (!row.ok) {
		stop(row.error);
	}
	const table = tableOf(row.value);
	const missing = row.value.features.find((feature) => !table.features.includes(feature));
	if (missing != null) {
		stop(`program ${row.value.name}: its table in cpuPrograms.ms does not ask ${missing}`);
	}
	let on: Vec<float32> = [];
	for (const feature of table.features) {
		on.push(row.value.features.includes(feature) ? 1.0 : 0.0);
	}
	const inputs = inputsOf(table, on);
	const shared: GPUShaderModuleDescriptor = gpu3dShaderModuleReflection(index);
	return { ...shared, cpu: { ...table.program, features: on, inputs } };
}
