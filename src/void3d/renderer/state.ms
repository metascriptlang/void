import { stop } from "../stop";
import { ProgramKey, Preset } from "../gpu3d";
import { UniformBlock } from "../material";
import { TextureId } from "../texture";
import { Vec3 } from "../../math/math3d";
import { PixelFormat } from "../../gpu/door";
import { Environment } from "../environment";
import { DrawContext, MeshId } from "../draw";
import { PassList } from "../passList";
import { ItemCulls } from "../itemCull";
import { ResidentRows } from "../residentRows";
import { OcclusionRuns } from "../occlusion";
import { DirShadowMap } from "../dirShadowMap";
import { CameraView } from "../camera";
import { ClusterFrame } from "../clusterFrame";
import { DistanceFog } from "../fog";
import { ImageId, ImageViewId, SamplerId } from "../../gpu/handles";

// h3d.scene.pbr.Renderer's `toneMode`, in ToneMapping's `mode` order: the curve the exposed
// colour goes through. Heaps defaults to Reinhard; void3d to Linear, which leaves every colour
// below 1 as it was (docs/VOID3D.md, tone curves).
export enum ToneMode {
	Linear,
	Reinhard,
	Filmic,
	Neutral,
}

export interface Renderer {
	readonly context: DrawContext;
	opaque: PassList;
	opaqueBins: PassList;
	alpha: PassList;
	additive: PassList;
	decal: PassList;
	decalAfterToneMap: PassList;
	beforeToneMap: PassList;
	afterToneMap: PassList;
	overlay: PassList;
	// The last accepted frame draws a SoftParticle in `alpha` or `additive`, so drawPhase needs the
	// scene depth for both.
	softParticles: boolean;
	cameraBlock: UniformBlock;
	lightBlock: UniformBlock;
	frameBlock: UniformBlock;
	sceneGlobals: Vec<UniformBlock>;
	// The frame block of the passes onto the tone-mapped colour: the colour a scene program writes
	// there is encoded and unexposed (FRAME_LINEAR 0, exposure 1, the linear curve), and
	// lateGlobals is sceneGlobals with it in the frame block's place.
	lateFrameBlock: UniformBlock;
	lateGlobals: Vec<UniformBlock>;
	lateFrameValues: Vec<float32>;
	// h3d.scene.RenderContext's `time` and `elapsedTime`, in seconds and 64-bit as Haxe's Float:
	// each beginFrame adds the elapsed time to the time, then writes the time into the frame
	// block as a float32. Void keeps no clock, so the elapsed time stays 0 until the caller sets
	// it (setElapsedTime); the time is the caller's to set too.
	time: float64;
	elapsedTime: float64;
	// Bevy's `GlobalsUniform.time` wraps at an hour; Heaps' `global.time` never does, so this is 0,
	// no wrap, until setTimeWrap.
	timeWrap: float64;
	// h3d.scene.pbr.Renderer's `exposure`, in its unit: stops of e, the multiplier exp(exposure),
	// 0 exposing nothing. Its toneMode is Linear, the one curve here (docs/VOID3D.md, M45).
	exposure: float32;
	toneMode: ToneMode;
	fog: DistanceFog | null;
	// The scene passes draw into an HDR target: scene programs write linear colour, and the
	// preset that set this exposes and encodes it in its own pass.
	linearOutput: boolean;
	// Forward's enabled outline draws opaque meshes with their normal MRT variants, but for the pbr
	// ones, whose normals are a pass of their own (forwardOutline.ms).
	normalMrt: boolean;
	// Whether the preset traces the frame in the camera's view after it.
	reflected: boolean;
	frameValues: Vec<float32>;
	// The eye a pbr key's view vector, a cube reflection and a distance fade start from
	// (setCameraPosition); a frame drawing any of them without one is refused.
	cameraPosition: Vec3 | null;
	// The view the camera block was resolved from (setCameraView), which the frame's lights are
	// clustered in; a frame with a positioned light and no view is refused.
	cameraView: CameraView | null;
	// Whether the opaque list reads `occlusion`, the view its preset drew the ambient occlusion
	// into after beginFrame; both are the preset's to set.
	occluded: boolean;
	occlusion: ImageViewId;
	clusters: ClusterFrame;
	// The light block as written: the caller's ambient and sun, then the clusters' fields, then
	// the cookie spot's record and the matrix to its map.
	lightValues: Vec<float32>;
	// The frame's cookie texture (the light block's LIGHT_COOKIE id), NO_TEXTURE without one.
	cookie: TextureId;
	// The last frame drew a material whose UV transform scrolls.
	readsTime: boolean;
	preset: Preset;
	// Per material, the key the last accepted frame draws it with, indexed like the context's.
	drawn: Vec<ProgramKey>;
	cullTrusted: Vec<boolean>;
	frameCulls: ItemCulls | null;
	// The opaque batches of this frame whose instances the GPU chose, null when it chose none.
	opaqueRuns: OcclusionRuns | null;
	resident: ResidentRows;
	// The keys beginFrame's checks resolve, kept apart from `drawn` until the frame is accepted.
	pairs: Vec<ProgramKey>;
	shadow: DirShadowMap | null;
	spotShadow: DirShadowMap | null;
	cubeShadow: DirShadowMap | null;
	// Whether the scene depth the owning renderer allocates is DepthStencil, so a material's
	// Pass.stencil can test it.
	depthStencil: boolean;
	// Whether the scene depth runs from 1 at the near plane to 0 at the far one (setReverseDepth).
	reversedDepth: boolean;
	// The camera block as written: the frame's camera, its projection turned for a reversed depth.
	cameraValues: Vec<float32>;
	// h3d.scene.pbr.Renderer's `env`: the image-based light of every pbr key (attachEnvironment).
	environment: Environment | null;
	// What a pbr key reads with no environment attached, made once per GPU context.
	blackCube: ImageId;
	blackCubeView: ImageViewId;
	blackCubeSampler: SamplerId;
	// The cookie slot's texel when no spot has a cookie or its texture is not drawable this
	// frame: clear, so a cookie that failed to upload lights nothing, as a material draws nothing.
	clearTexel: ImageId;
	clearTexelView: ImageViewId;
	screenMesh: MeshId;
	// The GPU context the handles in play belong to; 0 before the first frame.
	generation: int32;
	// The handles beginFrame rebuilt for a new context are still to be reported as new: set when
	// it adopts one, cleared when a frame is accepted, so a refused frame loses nothing.
	adoptPending: boolean;
	// Something changed since the last frame (V6: the host skips frames that would draw the
	// same image).
	changed: boolean;
	prepared: boolean;
	preparedFrame: uint32;
	// A prepare finished, so its targets hold a frame a later screen half may draw again.
	kept: boolean;
	culledCount: int32;
	meshLodScale: float64;
	closed: boolean;
}

// The scene depth a renderer allocates: DepthStencil only when it opted into stencils.
export function sceneDepthFormat(stencil: boolean): PixelFormat {
	return stencil ? PixelFormat.DepthStencil : PixelFormat.Depth;
}

export function isClosed(this renderer: Renderer): boolean {
	return renderer.closed;
}

export function stopOnClosed(call: string): void {
	stop(`${call} on a renderer that was closed`);
}
