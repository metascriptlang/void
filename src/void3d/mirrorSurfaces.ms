// The surfaces a frame's reflections leave, drawn once more over the scene's depth into a target of
// normals and roughness, as Hide's SSR draws its mask (hrt/prefab/rfx/SSR.hx drawMask @691af124)
// and Heaps' forward renderer its normals (h3d/scene/fwd/Renderer.hx NormalPass): the pbr items
// smooth enough to reflect, with programs linked on their stock rows, which the lit programs then
// need not write.
// PENDING3D: ssr-morphed-surface
import { Node, NodeKind, createNodeAt, stringValue } from "std/meta";
import { glslIr, glslLinkedIr } from "../shader/emit";
import { textNode } from "../shader/nodes";
import { SegmentModule, shaderBuild } from "../shader/program";
import { LoadAction, PixelFormat, endPass } from "../gpu/door";
import { Compare, RenderState } from "../gpu/state";
import { ColorAttachment, DepthAttachment, RenderTarget, beginPass, layoutOf } from "../gpu/target";
import { Vec4 } from "../math/math3d";
import { AppMaterialFamily, appMaterialFamily, programFor, rowStages } from "./appMaterialFamily";
import {
	DrawContext,
	DrawItem,
	NO_SCENE_TEXTURE,
	drawItemWith,
	endListRows,
	stageListRows,
} from "./draw";
import { PBR_ROUGHNESS, Program, ProgramError, ProgramKey, programRow } from "./gpu3d";
import { Material } from "./material";
import { mirrorLitFs, mirrorLitTexturedFs } from "./mirrorShader";
import { SSR_ROUGHEST } from "./post3d/ssr";
import { Renderer } from "./renderer";
import { litTexturedVs, litVs } from "./shader3d";

struct MirrorRow {
	name: string;
	module: SegmentModule;
}

macro mirrorRows(names: Node, vertex: Node, fragment: Node): Node {
	const vertexText: string = stringValue(vertex);
	const fragmentText: string = stringValue(fragment);
	const rows: Node[] = [];
	for (const name of names.elements) {
		const stages = rowStages(stringValue(name));
		if (!stages.ok) {
			error(stages.error, name);
		}
		const label: Node = textNode("mirror." + stringValue(name), name);
		const features: Node = textNode(stages.value.features.join(":"), name);
		const vertexNode: Node = textNode(vertexText, name);
		const fragmentNode: Node = textNode(fragmentText, name);
		rows.push(quote {
			({
				name: ${name},
				module: shaderBuild(${label}, ${vertexNode}, ${fragmentNode}, "",
					"segmentModule", [], ${features}),
			})
		});
	}
	return createNodeAt(NodeKind.ArrayLiteral, { elements: rows }, names.location);
}

const PLAIN: MirrorRow[] = mirrorRows(
	["litPbr", "skinLitPbr"],
	glslIr(litVs),
	glslLinkedIr(mirrorLitFs, litVs),
);
const TEXTURED: MirrorRow[] = mirrorRows(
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
	],
	glslIr(litTexturedVs),
	glslLinkedIr(mirrorLitTexturedFs, litTexturedVs),
);

let made: AppMaterialFamily | null = null;

function mirrorFamily(): AppMaterialFamily {
	const known: AppMaterialFamily | null = made;
	if (known !== null) {
		return known;
	}
	let names: string[] = [];
	let modules: SegmentModule[] = [];
	for (const row of PLAIN) {
		names.push(row.name);
		modules.push(row.module);
	}
	for (const row of TEXTURED) {
		names.push(row.name);
		modules.push(row.module);
	}
	const family: AppMaterialFamily = appMaterialFamily("mirror", names, modules);
	made = family;
	return family;
}

// The row of a pbr material's key that draws it here: what moves its vertices and bends its normal.
export function mirrorKey(key: ProgramKey): ProgramKey {
	return {
		...ProgramKey.of(key.program),
		premultiplied: key.premultiplied,
		pbr: true,
		normalMap: key.normalMap,
		pbrMaps: key.pbrMaps,
		parallax: key.parallax,
		occlusionUvB: key.occlusionUvB,
		skinned: key.skinned,
	};
}

// Whether `material` may reflect: a pbr one that writes the depth the rays start from, smoother
// than SSR_ROUGHEST unless a map says how smooth.
export function mirrors(context: DrawContext, material: Readonly<Material>): boolean {
	const key: ProgramKey = material.program;
	if (!key.pbr || !material.pass.depthWrite) {
		return false;
	}
	return (
		key.pbrMaps ||
		context.uniforms.values[material.uniforms.offset + PBR_ROUGHNESS] < SSR_ROUGHEST
	);
}

export interface MirrorSurfaces {
	target: RenderTarget;
	colors: Vec<ColorAttachment>;
	order: Vec<int32>;
}

export function reserve(this typeof MirrorSurfaces): MirrorSurfaces {
	return {
		target: RenderTarget.unallocated(PixelFormat.Rgba16f, true),
		colors: new Array(1),
		order: [],
	};
}

export function refusal(
	context: DrawContext,
	items: Readonly<Span<DrawItem>>,
): ProgramError | null {
	const family: AppMaterialFamily = mirrorFamily();
	for (let i = 0; i < items.length; i++) {
		if (!context.hasMaterial(items[i].material)) {
			continue;
		}
		const material: Borrow<Material> = context.materials[items[i].material.index];
		if (!mirrors(context, material)) {
			continue;
		}
		if (family.programFor(programRow(mirrorKey(material.program))) < 0) {
			return ProgramError.NotDrawn;
		}
	}
	return null;
}

const NOTHING: Vec4 = { x: 0.5, y: 0.5, z: 0.5, w: 0.0 };
// Nearer by less than two surfaces ever stand apart, because another program may round the same
// vertex to another depth.
const DEPTH_NUDGE: int32 = -4;
const DEPTH_NUDGE_SLOPE: float32 = -1.0;

// The opaque list beginFrame left in `core`, where it is what `depth` holds.
export function draw(
	this surfaces: MirrorSurfaces,
	core: Renderer,
	items: Readonly<Span<DrawItem>>,
	depth: DepthAttachment,
	width: int32,
	height: int32,
): void {
	const context: DrawContext = core.context;
	const family: AppMaterialFamily = mirrorFamily();
	surfaces.order.shrink(0);
	for (let i = 0; i < core.opaque.count; i++) {
		const at: int32 = core.opaque.indices[i];
		if (
			items[at].morph === null &&
			mirrors(context, context.materials[items[at].material.index])
		) {
			surfaces.order.push(at);
		}
	}
	surfaces.target.resize(width, height);
	surfaces.colors[0] = surfaces.target.asColor(LoadAction.Clear, NOTHING);
	beginPass(surfaces.colors, depth, "mirrors");
	const targets = layoutOf(surfaces.colors, depth);
	stageListRows(context, items, surfaces.order[0 .. surfaces.order.length]);
	for (let i = 0; i < surfaces.order.length; i++) {
		const item: Readonly<DrawItem> = items[surfaces.order[i]];
		const material: Borrow<Material> = context.materials[item.material.index];
		const state: RenderState = RenderState.defaults()
			.withCulling(material.pass.culling)
			.withDepth(false, Compare.LessEqual)
			.withDepthBias(DEPTH_NUDGE, DEPTH_NUDGE_SLOPE);
		drawItemWith(
			context,
			item,
			mirrorKey(material.program),
			state,
			targets,
			[core.cameraBlock, core.frameBlock],
			NO_SCENE_TEXTURE,
			family,
		);
	}
	endListRows(context);
	endPass();
}

export function close(this surfaces: MirrorSurfaces): void {
	surfaces.target.close();
}
