import { ShadowSamplingKind } from "../shadowSamplingKind";
import { Mat4, vec4 } from "../../math/math3d";
import { STEP_SHADOW_CASTERS, STEP_SHADOW_CULL, stepClock, endStep } from "../frameSteps";
import { ProgramError } from "../gpu3d";
import { PixelFormat, LoadAction, StoreAction, endPass } from "../../gpu/door";
import { FilterMode, RenderState, defaults, withCulling, withDepthClamp } from "../../gpu/state";
import { Feature, hasFeature } from "../../gpu/feature";
import {
	ColorAttachment,
	Sampler,
	beginPass,
	released,
	comparing,
	asHandle,
} from "../../gpu/target";
import {
	ArrayTarget,
	isCurrent,
	close,
	unallocated,
	allocate,
	asDepth,
	asTexture,
} from "../../gpu/arrayTarget";
import { Material, ShadowCasting, shadowFace } from "../material";
import { DEPTH_LAYOUT, drawDepths, resolve } from "../depthDraw";
import { DrawContext, DrawItem, SceneTexture, writeUniforms } from "../draw";
import { UniformError } from "../uniformPool";
import { filterFrustumInto, sortCasters } from "../passList";
import { drawDepthCopy } from "../shadowCopy";
import { Frustum3D, fromMatrix } from "../frustum";
import { CameraBasis } from "../camera";
import { ShadowKind, ShadowMode, DirShadowMap, stopOnClosed, stopOnLostBlocks } from "./state";
import { NO_SAMPLER } from "../../gpu/handles";

const SHADOW_PASS_NAMES: readonly string[] = ["sun shadow", "spot shadow", "cube shadow"];

const FAR_DEPTH: float32 = 1.0;

const NO_COLORS: Vec<ColorAttachment> = [];

export function castsAll(
	this shadow: DirShadowMap,
	items: Readonly<Span<DrawItem>>,
): Result<int32, ProgramError> {
	if (shadow.closed) { stopOnClosed("castsAll"); }
	return shadow.cast.resolve(shadow.context, items, (item, material) =>
		material.castShadows != ShadowCasting.Off && !item.notShadowCaster);
}

export function everyLayer(clips: Readonly<Span<Mat4>>): Vec<int32> {
	let layers: Vec<int32> = [];
	for (let i = 0; i < (clips.length as int32); i++) { layers.push(i); }
	return layers;
}

// The array with a layer per clip at least, made again when the size changed, a clip has no layer
// or its context was lost.
function fitted(target: ArrayTarget, size: int32, layers: int32): ArrayTarget {
	if (target.isCurrent() && target.size == size && target.layers >= layers) { return target; }
	target.close();
	const made: ArrayTarget = ArrayTarget.unallocated(size, layers, PixelFormat.Depth);
	made.allocate();
	return made;
}

// The pass each layer of `drawnLayers` takes in turn, depth only: the casters in that layer's
// frustum, drawn from its clip. The camera block holds one layer's clip at a time; a draw applies
// it as it is drawn.
export function drawLayers(
	shadow: DirShadowMap,
	items: Readonly<Span<DrawItem>>,
	bases: Readonly<Span<CameraBasis>>,
	clips: Readonly<Span<Mat4>>,
	drawnLayers: Readonly<Span<int32>>,
	intoStatic: boolean,
): int32 {
	const context: DrawContext = shadow.context;
	const shadowWritten: Result<int32, UniformError> =
		writeUniforms(context, shadow.shadowBlock, shadow.shadowValues);
	if (!shadowWritten.ok) { stopOnLostBlocks(); }
	const layers: int32 = clips.length as int32;
	if (intoStatic) {
		shadow.staticTarget = fitted(shadow.staticTarget, shadow.size, layers);
	} else {
		shadow.depthTarget = fitted(shadow.depthTarget, shadow.size, layers);
	}
	const target: ArrayTarget = intoStatic ? shadow.staticTarget : shadow.depthTarget;
	const copied: boolean = !intoStatic && shadow.mode == ShadowMode.Mixed;
	const compares: boolean = shadow.samplingKind == ShadowSamplingKind.Pcf5;
	if (shadow.sampler.handle == NO_SAMPLER || shadow.sampler.generation != target.generation ||
		shadow.sampler.comparison != compares) {
		shadow.sampler = shadow.sampler.released();
		shadow.sampler = compares ? Sampler.comparing(FilterMode.Linear, shadow.sampler.wrap) :
			Sampler.create(FilterMode.Nearest, shadow.sampler.wrap);
	}
	const anyCasters: boolean = shadow.casters.count > 0;
	let cullStart: float64 = stepClock();
	if (anyCasters) { sortCasters(shadow.casters, items); }
	cullStart = endStep(STEP_SHADOW_CULL, cullStart);
	shadow.layerCasters.count = 0;
	let drawn: int32 = 0;
	for (const layer of drawnLayers) {
		cullStart = stepClock();
		if (anyCasters) {
			const _culled: int32 = filterFrustumInto(
				shadow.layerCasters, shadow.casters, items, context.meshData,
				casterFrustum(shadow, clips[layer]),
			);
		}
		const _filtered: float64 = endStep(STEP_SHADOW_CULL, cullStart);
		clips[layer].writeTo(shadow.cameraValues[0..16], 0);
		shadow.cameraValues[16] = bases[layer].right.x;
		shadow.cameraValues[17] = bases[layer].right.y;
		shadow.cameraValues[18] = bases[layer].right.z;
		shadow.cameraValues[20] = bases[layer].up.x;
		shadow.cameraValues[21] = bases[layer].up.y;
		shadow.cameraValues[22] = bases[layer].up.z;
		const cameraWritten: Result<int32, UniformError> =
			writeUniforms(context, shadow.cameraBlock, shadow.cameraValues);
		if (!cameraWritten.ok) { stopOnLostBlocks(); }
		beginPass(NO_COLORS, target.asDepth(
			layer, LoadAction.Clear, FAR_DEPTH, StoreAction.Store,
		), SHADOW_PASS_NAMES[shadow.kind as int32]);
		if (copied) {
			drawDepthCopy(shadow.copy, shadow.staticTarget.asTexture(), layer, DEPTH_LAYOUT);
		}
		const castStart: float64 = stepClock();
		drawCasters(shadow, items);
		const _cast: float64 = endStep(STEP_SHADOW_CASTERS, castStart);
		endPass();
		drawn = drawn + shadow.layerCasters.count;
	}
	shadow.casterCount = drawn;
	return drawn;
}

// The sun's casters draw with depth clamp where the device has it (Bevy's UNCLIPPED_DEPTH_ORTHO,
// Heaps' setDepthClamp in CascadeShadowMap), so a caster in front of a layer's near plane still
// writes its depth at the plane. Without it a cascade's box reaches back to the nearest caster.
export function castersClamp(shadow: DirShadowMap): boolean {
	return shadow.kind == ShadowKind.Sun && shadow.clampCasters &&
		hasFeature(Feature.DepthClipControl);
}

// The layer's frustum for culling casters; clamped casters ignore its near plane, as Bevy
// culls them with intersects_obb(.., false, true), because one in front of it still shades.
function casterFrustum(shadow: DirShadowMap, clip: Mat4): Frustum3D {
	const frustum: Frustum3D = Frustum3D.fromMatrix(clip);
	return castersClamp(shadow) ? { ...frustum, nearPlane: vec4(0.0, 0.0, 0.0, 1.0) } : frustum;
}

// A caster's state in the shadow pass: its own culling, and no stencil, which the Depth map has
// no bits for.
export function casterState(this material: Readonly<Material>): RenderState {
	return RenderState.defaults().withCulling(material.shadowFace());
}

function drawCasters(shadow: DirShadowMap, items: Readonly<Span<DrawItem>>): void {
	const clamp: boolean = castersClamp(shadow);
	drawDepths(
		shadow.context, items, shadow.layerCasters.indices[0..shadow.layerCasters.count],
		shadow.cast.keys, shadow.globals, (material) => material.casterState().withDepthClamp(clamp),
	);
}

export function sceneTexture(this shadow: DirShadowMap): SceneTexture {
	if (shadow.closed) { stopOnClosed("sceneTexture"); }
	const sampled: ArrayTarget =
		shadow.mode == ShadowMode.Static ? shadow.staticTarget : shadow.depthTarget;
	return { view: sampled.asTexture(), sampler: shadow.sampler.asHandle() };
}
