import { ShadowSamplingKind } from "../shadowSamplingKind";
import { Mat4 } from "../../math/math3d";
import { Sampler } from "../../gpu/target";
import { ArrayTarget } from "../../gpu/arrayTarget";
import { UniformBlock } from "../material";
import { DepthPrograms } from "../depthDraw";
import { DrawContext } from "../draw";
import { PassList } from "../passList";
import { DepthCopy } from "../shadowCopy";
import { CascadeConfig } from "../cascades";

export enum ShadowKind {
	Sun,
	Spot,
	Cube,
}

// Static draws the staticShadows casters once into a cached map and samples it until
// invalidateStatic; Mixed starts each frame from that map and draws the other casters over it,
// from the same light view.
export enum ShadowMode {
	Dynamic,
	Static,
	Mixed,
}

export enum CascadeBoxNear {
	Auto,
	Slice,
	Casters,
}

export interface DirShadowMap {
	context: DrawContext;
	size: int32;
	kind: ShadowKind;
	bias: float32;
	normalBias: float32;
	// opacity is Godot's shadow_opacity; Heaps' DefaultShadowMap tints by a colour instead.
	opacity: float32;
	samplingKind: ShadowSamplingKind;
	// In texels; Heaps' pcfScale is the same number, divided by the map's width in the shader.
	pcfScale: float32;
	// Bevy's CascadeShadowConfig for the sun; null keeps one map fitted to the casters in view.
	cascades: CascadeConfig | null;
	// Off draws the sun's casters unclamped even where the device could clamp them.
	clampCasters: boolean;
	// Where a cascade's box starts: Auto keeps the slice's near side when casters clamp and
	// reaches back to the nearest caster otherwise.
	boxNear: CascadeBoxNear;
	// View distances the single map is fitted between; below 0 keeps the camera's near or far.
	minDist: float32;
	maxDist: float32;
	// Fits the view's corners between the casters' lowest and highest world y, for a view and a
	// light looking down.
	autoHeightPlanes: boolean;
	depthTarget: ArrayTarget;
	mode: ShadowMode;
	staticTarget: ArrayTarget;
	staticCurrent: boolean;
	// The light view each layer of staticTarget was drawn from.
	staticClips: Vec<Mat4>;
	staticRedraws: int32;
	copy: DepthCopy;
	sampler: Sampler;
	casters: PassList;
	layerCasters: PassList;
	cast: DepthPrograms;
	cameraBlock: UniformBlock;
	shadowBlock: UniformBlock;
	cameraValues: Vec<float32>;
	shadowValues: Vec<float32>;
	globals: Vec<UniformBlock>;
	viewProj: Mat4;
	casterCount: int32;
	closed: boolean;
}

export function isClosed(this shadow: DirShadowMap): boolean {
	return shadow.closed;
}

export function stopOnClosed(call: string): void {
	console.log(`void3d: ${call} on a shadow map that was closed`);
	unreachable;
}

export function stopOnLostBlocks(): void {
	console.log("void3d: drawShadows found its uniform blocks given back");
	unreachable;
}
