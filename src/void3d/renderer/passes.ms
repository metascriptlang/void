import { stop } from "../stop";
import { ProgramKey } from "../gpu3d";
import { Phase, isDecalPhase, isLatePhase, isTonePhase, UniformBlock } from "../material";
import { TextureId, isTexture } from "../texture";
import { TargetLayout } from "../../gpu/target";
import { PixelFormat } from "../../gpu/door";
import { Environment } from "../environment";
import { asTexture } from "../../gpu/cubeTarget";
import {
	DrawContext,
	DrawItem,
	MaterialId,
	drawItem,
	SceneTexture,
	NO_SCENE_TEXTURE,
	hasMaterial,
	hasMesh,
	hasTexture,
	keepsItsTexture,
	keepsItsUniforms,
	samplerOf,
	textureReady,
	viewOf,
} from "../draw";
import { ListPart, PassList, drawPassList } from "../passList";
import { screenItem } from "../screenFx";
import { DirShadowMap, sceneTexture } from "../dirShadowMap";
import { ClusterFrame, clusterSampler, clustersView, recordsView } from "../clusterFrame";
import { RendererError, meshError, materialError } from "./errors";
import { Renderer, stopOnClosed } from "./state";
import { shadowOwner } from "./shadows";
import { ImageViewId, NO_VIEW, SamplerId } from "../../gpu/handles";

const NO_GLOBALS: Vec<UniformBlock> = [];

// A frame without one of the maps binds another in its slot: the absent light's part of the
// block is zero, so its lookup answers lit before it reads the map.
function sceneTextureOf(renderer: Renderer): SceneTexture {
	const context: DrawContext = renderer.context;
	const clusters: ClusterFrame = renderer.clusters;
	const shadows: SceneTexture = {
		...shadowTextureOf(renderer),
		lightRecords: clusters.recordsView(),
		clusterRecords: clusters.clustersView(),
		clusterSampler: clusters.clusterSampler(),
	};
	const cookie: TextureId = renderer.cookie;
	const drawable: boolean = cookie.isTexture() && context.hasTexture(cookie) &&
		context.textureReady(cookie.index);
	const lit: SceneTexture = {
		...shadows,
		cookieView: drawable ? context.viewOf(cookie) : renderer.clearTexelView,
		cookieSampler: drawable ? context.samplerOf(cookie) : renderer.blackCubeSampler,
		occlusion: context.standIns.whiteView,
	};
	const environment: Environment | null = renderer.environment;
	if (environment === null) {
		return {
			...lit,
			envDiffuse: renderer.blackCubeView,
			envSpecular: renderer.blackCubeView,
			envSampler: renderer.blackCubeSampler,
		};
	}
	return {
		...lit,
		envDiffuse: environment.diffuse.asTexture(),
		envSpecular: environment.specular.asTexture(),
		envSampler: environment.sampler,
	};
}

function shadowTextureOf(renderer: Renderer): SceneTexture {
	const owner: DirShadowMap | null = shadowOwner(renderer);
	if (owner === null) { return NO_SCENE_TEXTURE; }
	const first: SceneTexture = owner.sceneTexture();
	const shadow: DirShadowMap | null = renderer.shadow;
	const spotShadow: DirShadowMap | null = renderer.spotShadow;
	const cubeShadow: DirShadowMap | null = renderer.cubeShadow;
	const sun: SceneTexture = shadow === null ? first : shadow.sceneTexture();
	const spot: SceneTexture = spotShadow === null ? first : spotShadow.sceneTexture();
	const point: SceneTexture = cubeShadow === null ? first : cubeShadow.sceneTexture();
	return {
		view: sun.view, sampler: sun.sampler, spotView: spot.view, spotSampler: spot.sampler,
		cubeView: point.view,
	};
}

// fwd.Renderer's default, alpha and additive passes, into the current pass (`targets` is
// its attachment layout), with the camera and lights applied to every item and each drawn with
// the program beginFrame resolved for it: `items` must be the span that beginFrame accepted.
export function drawPassLists(
	renderer: Renderer,
	items: Readonly<Span<DrawItem>>,
	targets: TargetLayout,
): void {
	if (renderer.closed) { stopOnClosed("drawPassLists"); }
	drawPhase(renderer, Phase.Opaque, items, targets);
	drawPhase(renderer, Phase.Alpha, items, targets);
	drawPhase(renderer, Phase.Additive, items, targets);
}

// Scene programs write linear colour exactly when the core's linearOutput says so, and only an
// Rgba16f target holds it; any other pairing shows wrong colours with no error.
function stopOnColourSpace(renderer: Renderer, targets: TargetLayout): void {
	const written: string = renderer.linearOutput ? "linear" : "encoded";
	stop(`drawPhase writes ${written} colour into a ${targets.color0.toString()} ` +
		"target; linear colour goes into Rgba16f only, through an HDR preset");
}

// fwd.Renderer's renderPass(output, get(name)): one of the lists into the current pass, for a
// preset that sends its lists to different targets. The tone-map phases are pbr.Renderer's
// draw("beforeTonemapping"), draw("afterTonemapping") and draw("overlay")
// (Renderer.hx:704,713,717): BeforeToneMap into the colour the scene passes write, AfterToneMap
// and Overlay into the tone-mapped one, which is encoded, never Rgba16f; each with the scene depth
// attached, which they test and write as a mesh drawn into the pass does (the targets carry the
// depth the scene pass stored). `depthView` is the opaque scene's depth, a texture the pass does
// not attach, which Alpha and Additive need in a frame with `softParticles`. `part` draws those
// items of the list alone.
export function drawPhase(
	renderer: Renderer,
	phase: Phase,
	items: Readonly<Span<DrawItem>>,
	targets: TargetLayout,
	depthView: ImageViewId = NO_VIEW,
	part: ListPart | null = null,
): void {
	if (renderer.closed) { stopOnClosed("drawPhase"); }
	if (isDecalPhase(phase)) { stopOnDecalPhase(phase); }
	const late: boolean = isLatePhase(phase);
	if (late) {
		if (targets.color0 == PixelFormat.Rgba16f) {
			stopOnLinearTarget(phase, targets);
		}
	} else if ((targets.color0 == PixelFormat.Rgba16f) != renderer.linearOutput) {
		stopOnColourSpace(renderer, targets);
	}
	if (isTonePhase(phase) && targets.depth == PixelFormat.None) {
		stopOnMissingDepth(phase);
	}
	const blended: boolean = phase == Phase.Alpha || phase == Phase.Additive;
	if (blended && renderer.softParticles && depthView == NO_VIEW) {
		stopOnMissingSceneDepth(phase);
	}
	let scene: SceneTexture = { ...sceneTextureOf(renderer), depthView: depthView };
	if (renderer.occluded && phase == Phase.Opaque) { scene.occlusion = renderer.occlusion; }
	if (part !== null) {
		drawPassList(
			renderer.context, part.order[0..part.order.length], part.bins[0..part.bins.length],
			items, renderer.drawn, targets, late ? renderer.lateGlobals : renderer.sceneGlobals,
			scene, renderer.frameCulls, renderer.resident,
		);
		return;
	}
	const count: int32 = renderer.phaseCount(phase);
	drawPassList(
		renderer.context, renderer.listOf(phase).indices[0..count],
		renderer.listOf(phase).bins[0..count], items,
		renderer.drawn, targets, late ? renderer.lateGlobals : renderer.sceneGlobals,
		scene, renderer.frameCulls, renderer.resident,
		phase == Phase.Opaque ? renderer.opaqueRuns : null,
	);
}

function stopOnLinearTarget(phase: Phase, targets: TargetLayout): void {
	stop(`drawPhase(${phase.toString()}) into a ${targets.color0.toString()} ` +
		"target; the tone-mapped colour is encoded");
}

function stopOnMissingSceneDepth(phase: Phase): void {
	stop(`drawPhase(${phase.toString()}) with a soft particle and no scene depth ` +
		"to bind; pass a copy of the depth the opaque list left");
}

function stopOnMissingDepth(phase: Phase): void {
	stop(`drawPhase(${phase.toString()}) into a pass with no depth attachment; ` +
		"the scene depth is what it tests");
}

function stopOnDecalPhase(phase: Phase): void {
	stop(`drawPhase(${phase.toString()}) has no scene depth to bind; drawDecals ` +
		"draws the decal lists");
}

function stopOnPhaseWithoutDecals(phase: Phase): void {
	stop(`drawDecals(${phase.toString()}); drawPhase draws that list`);
}

function stopOnEncodedDecals(targets: TargetLayout): void {
	stop(`drawDecals(DecalAfterToneMap) into a ${targets.color0.toString()} ` +
		"target; the tone-mapped colour is encoded");
}

// h3d.scene.pbr.Renderer's draw("beforeTonemappingDecal") and draw("afterTonemappingDecal")
// (Renderer.hx:864,873): the list of `phase` into the current pass, which has no depth
// attachment, with `depthView` (the depth target the scene was drawn into) and `depthSampler`
// bound at SCENE_DEPTH_VIEW_SLOT. The tone-mapped colour is encoded, never Rgba16f.
export function drawDecals(
	renderer: Renderer,
	phase: Phase,
	items: Readonly<Span<DrawItem>>,
	targets: TargetLayout,
	depthView: ImageViewId,
	depthSampler: SamplerId,
): void {
	if (renderer.closed) { stopOnClosed("drawDecals"); }
	if (!isDecalPhase(phase)) {
		stopOnPhaseWithoutDecals(phase);
	}
	const linear: boolean = phase == Phase.Decal && renderer.linearOutput;
	if ((targets.color0 == PixelFormat.Rgba16f) != linear) {
		if (phase == Phase.Decal) { stopOnColourSpace(renderer, targets); }
		stopOnEncodedDecals(targets);
	}
	if (targets.depth != PixelFormat.None) {
		stop("drawDecals into a pass with a depth attachment; the scene depth is " +
			"the texture the decals read");
	}
	const scene: SceneTexture = {
		...sceneTextureOf(renderer), depthView: depthView, depthSampler: depthSampler,
	};
	const count: int32 = renderer.phaseCount(phase);
	drawPassList(
		renderer.context, renderer.listOf(phase).indices[0..count],
		renderer.listOf(phase).bins[0..count], items,
		renderer.drawn, targets,
		renderer.sceneGlobals, scene, renderer.frameCulls, renderer.resident,
	);
}

// How many items of `phase` the frame beginFrame accepted draws, after culling.
export function phaseCount(this renderer: Renderer, phase: Phase): int32 {
	if (renderer.closed) { stopOnClosed("phaseCount"); }
	return renderer.listOf(phase).count;
}

// Whether one of them has a material whose family reads `texture`.
export function phaseReads(
	this renderer: Renderer, phase: Phase, items: Readonly<Span<DrawItem>>, texture: TextureId,
): boolean {
	const count: int32 = renderer.phaseCount(phase);
	for (let i = 0; i < count; i++) {
		const material: MaterialId = items[renderer.listOf(phase).indices[i]].material;
		if (renderer.context.materials[material.index].appTextures.includes(texture)) {
			return true;
		}
	}
	return false;
}

function listOf(this renderer: Renderer, phase: Phase): Borrow<PassList> {
	match (phase) {
		Phase.Opaque => { return renderer.opaque; },
		Phase.Alpha => { return renderer.alpha; },
		Phase.Additive => { return renderer.additive; },
		Phase.Decal => { return renderer.decal; },
		Phase.DecalAfterToneMap => { return renderer.decalAfterToneMap; },
		Phase.BeforeToneMap => { return renderer.beforeToneMap; },
		Phase.AfterToneMap => { return renderer.afterToneMap; },
		Phase.Overlay => { return renderer.overlay; },
	}
}

// ScreenFx.render: `material` (a Fullscreen-layout material of the renderer's context, drawn
// with its own program) over the whole current pass.
export function drawScreen(
	renderer: Renderer,
	material: MaterialId,
	targets: TargetLayout,
): Result<int32, RendererError> {
	if (renderer.closed) { stopOnClosed("drawScreen"); }
	const context: DrawContext = renderer.context;
	if (!context.hasMesh(renderer.screenMesh)) {
		return Result.err(meshError(context, renderer.screenMesh));
	}
	if (!context.hasMaterial(material)) { return Result.err(materialError(context, material)); }
	if (!context.keepsItsUniforms(material)) {
		return Result.err(RendererError.UniformsReplaced);
	}
	if (!context.keepsItsTexture(material)) { return Result.err(RendererError.TextureReplaced); }
	const program: ProgramKey = context.materials[material.index].program;
	drawItem(context, screenItem(renderer.screenMesh, material), program, targets, NO_GLOBALS);
	return Result.ok(1);
}
