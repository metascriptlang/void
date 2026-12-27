// The normals and roughness of the scene's pbr surfaces, drawn once more over its depth, as Heaps'
// forward renderer draws its normals (h3d/scene/fwd/Renderer.hx NormalPass) and Hide's SSR its mask
// (hrt/prefab/rfx/SSR.hx drawMask @691af124): with programs linked on the items' stock rows, which
// the lit programs then need not write.
import { Node, NodeKind, createNodeAt, stringValue } from "std/meta";
import { glslIr, glslLinkedIr } from "../shader/emit";
import { textNode } from "../shader/nodes";
import { SegmentModule, shaderBuild } from "../shader/program";
import { Compare, RenderState } from "../gpu/state";
import { TargetLayout } from "../gpu/target";
import { AppMaterialFamily, appMaterialFamily, programFor, rowStages } from "./appMaterialFamily";
import {
	DrawContext,
	DrawItem,
	NO_SCENE_TEXTURE,
	drawBatchWith,
	endListRows,
	stageListRows,
} from "./draw";
import { ProgramKey, programRow } from "./gpu3d";
import { Material, UniformBlock } from "./material";
import { litTexturedVs, litVs } from "./shader3d";
import { normalsLitFs, normalsLitTexturedFs } from "./surfaceNormalsShader";

struct NormalsRow {
	name: string;
	module: SegmentModule;
}

macro normalsRows(names: Node, vertex: Node, fragment: Node): Node {
	const vertexText: string = stringValue(vertex);
	const fragmentText: string = stringValue(fragment);
	const rows: Node[] = [];
	for (const name of names.elements) {
		const stages = rowStages(stringValue(name));
		if (!stages.ok) {
			error(stages.error, name);
		}
		const product: Node = textNode(
			stages.value.needsVertexStorage ? "storedSegmentModule" : "segmentModule",
			name,
		);
		const label: Node = textNode("normals." + stringValue(name), name);
		const features: Node = textNode(stages.value.features.join(":"), name);
		const vertexNode: Node = textNode(vertexText, name);
		const fragmentNode: Node = textNode(fragmentText, name);
		rows.push(quote {
			({
				name: ${name},
				module: shaderBuild(${label}, ${vertexNode}, ${fragmentNode}, "",
					${product}, [], ${features}),
			})
		});
	}
	return createNodeAt(NodeKind.ArrayLiteral, { elements: rows }, names.location);
}

// Its tables are the function's own, so an app that calls none of this links none of them.
let made: AppMaterialFamily | null = null;

export function normalsFamily(): AppMaterialFamily {
	const known: AppMaterialFamily | null = made;
	if (known !== null) {
		return known;
	}
	const plain: NormalsRow[] = normalsRows(
		["litPbr", "skinLitPbr", "litPbrMorphed", "skinLitPbrJointStorageMorphed"],
		glslIr(litVs),
		glslLinkedIr(normalsLitFs, litVs),
	);
	const textured: NormalsRow[] = normalsRows(
		[
			"litTexturedPbr",
			"litTexturedPbrNormalMap",
			"litTexturedPbrMaps",
			"litTexturedPbrMapsNormalMap",
			"litTexturedPbrMapsNormalMapParallax",
			"litTexturedPbrMapsUvB",
			"litTexturedPbrMapsNormalMapUvB",
			"litTexturedPbrMapsNormalMapUvBParallax",
			"skinLitTexturedPbr",
			"skinLitTexturedPbrNormalMap",
			"skinLitTexturedPbrMaps",
			"skinLitTexturedPbrMapsNormalMap",
			"skinLitTexturedPbrMapsNormalMapParallax",
			"skinLitTexturedPbrMapsUvB",
			"skinLitTexturedPbrMapsNormalMapUvB",
			"skinLitTexturedPbrMapsNormalMapUvBParallax",
			"litTexturedPbrMorphed",
			"litTexturedPbrNormalMapMorphed",
			"litTexturedPbrMapsMorphed",
			"litTexturedPbrMapsNormalMapMorphed",
			"litTexturedPbrMapsNormalMapParallaxMorphed",
			"litTexturedPbrMapsUvBMorphed",
			"litTexturedPbrMapsNormalMapUvBMorphed",
			"litTexturedPbrMapsNormalMapUvBParallaxMorphed",
			"skinLitTexturedPbrJointStorageMorphed",
			"skinLitTexturedPbrNormalMapJointStorageMorphed",
			"skinLitTexturedPbrMapsJointStorageMorphed",
			"skinLitTexturedPbrMapsNormalMapJointStorageMorphed",
			"skinLitTexturedPbrMapsNormalMapParallaxJointStorageMorphed",
			"skinLitTexturedPbrMapsUvBJointStorageMorphed",
			"skinLitTexturedPbrMapsNormalMapUvBJointStorageMorphed",
			"skinLitTexturedPbrMapsNormalMapUvBParallaxJointStorageMorphed",
		],
		glslIr(litTexturedVs),
		glslLinkedIr(normalsLitTexturedFs, litTexturedVs),
	);
	let names: string[] = [];
	let modules: SegmentModule[] = [];
	for (const row of plain) {
		names.push(row.name);
		modules.push(row.module);
	}
	for (const row of textured) {
		names.push(row.name);
		modules.push(row.module);
	}
	const family: AppMaterialFamily = appMaterialFamily("normals", names, modules);
	made = family;
	return family;
}

// The row a pbr key's normals are drawn with: what moves its vertices and bends its normal.
export function normalsKey(key: ProgramKey, morphed: boolean): ProgramKey {
	return {
		...ProgramKey.of(key.program),
		premultiplied: key.premultiplied,
		pbr: true,
		normalMap: key.normalMap,
		pbrMaps: key.pbrMaps,
		parallax: key.parallax,
		occlusionUvB: key.occlusionUvB,
		skinned: key.skinned,
		jointStorage: key.skinned && morphed,
		morphed: morphed,
	};
}

export function drawsNormals(key: ProgramKey, morphed: boolean): boolean {
	return key.pbr && normalsFamily().programFor(programRow(normalsKey(key, morphed))) >= 0;
}

// Another program may round the same vertex to a depth a few steps further. No slope in it: one
// pixel of slope puts a floor's normal over the foot of what stands on it.
const DEPTH_NUDGE: int32 = -4;

// The items at `order` into the current pass, whose depth is what the scene left.
export function drawNormals(
	context: DrawContext,
	items: Readonly<Span<DrawItem>>,
	order: Readonly<Span<int32>>,
	targets: TargetLayout,
	globals: Readonly<Span<UniformBlock>>,
): void {
	const family: AppMaterialFamily = normalsFamily();
	stageListRows(context, items, order);
	let i: int32 = 0;
	for (let batch = 0; batch < (context.listCounts.length as int32); batch++) {
		const item: Readonly<DrawItem> = items[order[i]];
		const end: int32 = i + context.listCounts[batch];
		const material: Borrow<Material> = context.materials[item.material.index];
		const state: RenderState = RenderState.defaults()
			.withCulling(material.pass.culling)
			.withDepth(false, Compare.LessEqual)
			.withDepthBias(DEPTH_NUDGE, 0.0);
		drawBatchWith(
			context,
			items,
			order[i..end],
			normalsKey(material.program, item.morph !== null),
			state,
			targets,
			globals,
			NO_SCENE_TEXTURE,
			family,
		);
		i = end;
	}
	endListRows(context);
}
