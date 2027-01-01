import { registerStockGroup } from "../stockRows";
import { stop } from "../stop";
import { ShadowSamplingKind } from "../shadowSamplingKind";
import { identity } from "../../math/math3d";
import {
	VERTEX_UNIFORM_SLOT,
	VERTEX_UNIFORM_LENGTH,
	SHADOW_UNIFORM_SLOT,
	SHADOW_UNIFORM_LENGTH,
} from "../gpu3d";
import { PixelFormat, PassState, passState } from "../../gpu/door";
import { FilterMode, Wrap } from "../../gpu/state";
import { released } from "../../gpu/target";
import { ArrayTarget, unallocated, close } from "../../gpu/arrayTarget";
import { UniformBlock, Phase } from "../material";
import { DepthPrograms, none } from "../depthDraw";
import { DrawContext, requireOpen } from "../draw";
import { UniformError, disownRange, fits } from "../uniformPool";
import { PassList, forPhase } from "../passList";
import { DepthCopy, closeDepthCopy, empty } from "../shadowCopy";
import { reserveOwned } from "../ownedBlock";
import {
	ShadowKind,
	ShadowMode,
	CascadeBoxNear,
	DirShadowMap,
	stopOnClosed,
	stopOnLostBlocks,
} from "./state";
import { NO_SAMPLER } from "../../gpu/handles";

export enum ShadowError {
	UniformPoolFull,
	Size,
}

export const DIR_SHADOW_UNIFORM_LENGTH: int32 = VERTEX_UNIFORM_LENGTH + SHADOW_UNIFORM_LENGTH;

// Heaps' Shadows.bias default, in [0, 1] map depth.
export const DEFAULT_SHADOW_BIAS: float32 = 0.01;

export function create(
	this typeof DirShadowMap,
	context: DrawContext,
	size: int32,
): Result<DirShadowMap, ShadowError> {
	registerShadowRows();
	return buildMap(context, size, ShadowKind.Sun);
}

export function createSpot(
	this typeof DirShadowMap,
	context: DrawContext,
	size: int32,
): Result<DirShadowMap, ShadowError> {
	registerShadowRows();
	return buildMap(context, size, ShadowKind.Spot);
}

export function createCube(
	this typeof DirShadowMap,
	context: DrawContext,
	size: int32,
): Result<DirShadowMap, ShadowError> {
	registerShadowRows();
	return buildMap(context, size, ShadowKind.Cube);
}

// What a frame with a shadow map draws beside its materials: every caster, and the shadowed twins
// of the plain and cut rows.
function registerShadowRows(): void {
	// A file's skinned and morphed casters are its own rows (gltfRows.ms).
	registerStockGroup("*", "SHADOW",
		"CUTOUT:PBR:UV_TRANSFORM:BACK_TEXTURE:DISSOLVE:PARALLAX:OCCLUSION_UV_B");
	registerStockGroup("*", "CORE", "SHADOWED!:SHADOW_PCF5:CUTOUT");
	registerStockGroup("*", "PIXEL_ART", "SHADOWED!:SHADOW_PCF5:CUTOUT");
}

function zeroed(length: int32): Vec<float32> {
	let values: Vec<float32> = new Array(length);
	for (let i = 0; i < length; i++) { values[i] = 0.0; }
	return values;
}

function buildMap(
	context: DrawContext, size: int32, kind: ShadowKind,
): Result<DirShadowMap, ShadowError> {
	context.requireOpen("DirShadowMap.create");
	if (size <= 0) { return Result.err(ShadowError.Size); }
	const blocks: Vec<int32> = [VERTEX_UNIFORM_LENGTH, SHADOW_UNIFORM_LENGTH];
	if (!context.uniforms.fits(blocks).ok) { return Result.err(ShadowError.UniformPoolFull); }
	const cameraBlock: UniformBlock =
		reserveOwned(context, VERTEX_UNIFORM_SLOT, VERTEX_UNIFORM_LENGTH);
	const shadowBlock: UniformBlock =
		reserveOwned(context, SHADOW_UNIFORM_SLOT, SHADOW_UNIFORM_LENGTH);
	return Result.ok({
		context: context,
		size: size,
		kind: kind,
		bias: DEFAULT_SHADOW_BIAS,
		normalBias: 0.0,
		opacity: 1.0,
		samplingKind: ShadowSamplingKind.None,
		pcfScale: 1.0,
		cascades: null,
		clampCasters: true,
		boxNear: CascadeBoxNear.Auto,
		minDist: -1.0,
		maxDist: -1.0,
		autoHeightPlanes: false,
		depthTarget: ArrayTarget.unallocated(size, 1, PixelFormat.Depth),
		mode: ShadowMode.Dynamic,
		staticTarget: ArrayTarget.unallocated(size, 1, PixelFormat.Depth),
		staticCurrent: false,
		staticClips: [],
		staticRedraws: 0,
		copy: DepthCopy.empty(),
		sampler: {
			filter: FilterMode.Nearest, wrap: Wrap.Clamp, handle: NO_SAMPLER, generation: 0,
		},
		casters: PassList.forPhase(Phase.Opaque),
		layerCasters: PassList.forPhase(Phase.Opaque),
		cast: DepthPrograms.none(),
		cameraBlock: cameraBlock,
		shadowBlock: shadowBlock,
		cameraValues: zeroed(VERTEX_UNIFORM_LENGTH),
		shadowValues: zeroed(SHADOW_UNIFORM_LENGTH),
		globals: [cameraBlock],
		viewProj: identity(),
		casterCount: 0,
		closed: false,
	});
}

export function closeDirShadow(shadow: DirShadowMap): void {
	if (shadow.closed) { stopOnClosed("closeDirShadow"); }
	if (passState() != PassState.None) { stop("closeDirShadow with a pass open; endPass ends it"); }
	shadow.depthTarget.close();
	shadow.staticTarget.close();
	closeDepthCopy(shadow.copy);
	shadow.sampler = shadow.sampler.released();
	const camera: Result<int32, UniformError> =
		disownRange(shadow.context.uniforms, shadow.cameraBlock);
	const block: Result<int32, UniformError> =
		disownRange(shadow.context.uniforms, shadow.shadowBlock);
	if (!camera.ok || !block.ok) { stopOnLostBlocks(); }
	shadow.closed = true;
}
