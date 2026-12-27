import { stop } from "../stop";
import {
	Preset,
	VERTEX_UNIFORM_SLOT,
	VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_SLOT,
	LIGHT_UNIFORM_LENGTH,
	FRAME_UNIFORM_SLOT,
	FRAME_UNIFORM_LENGTH,
	destroyBuffer,
} from "../gpu3d";
import { Phase, UniformBlock } from "../material";
import { NO_TEXTURE } from "../texture";
import { PassState, passState, contextGeneration } from "../../gpu/door";
import {
	DrawContext,
	MeshId,
	MeshUploadError,
	addMesh,
	releaseMesh,
	HandleError,
	hasMesh,
	requireOpen,
} from "../draw";
import { UniformError, disownRange, fits } from "../uniformPool";
import { reserveOwned } from "../ownedBlock";
import { PassList } from "../passList";
import { screenMesh } from "../screenFx";
import { ResidentRows, releaseResidentRows } from "../residentRows";
import { ClusterConfig } from "../clusters";
import { ClusterFrame, closeClusterFrame } from "../clusterFrame";
import { RendererError } from "./errors";
import { ToneMode, Renderer, stopOnClosed } from "./state";
import { closeStandIns } from "./standIns";
import { BufferId, NO_BUFFER, NO_IMAGE, NO_SAMPLER, NO_VIEW } from "../../gpu/handles";

// Floats of the uniform pool the core reserves: camera, lights, the frame block and the late one.
export const RENDERER_UNIFORM_LENGTH: int32 =
	VERTEX_UNIFORM_LENGTH + LIGHT_UNIFORM_LENGTH + FRAME_UNIFORM_LENGTH + FRAME_UNIFORM_LENGTH;

// Reserves the camera, light and frame blocks and adds the screen triangle's mesh to `context`. No
// GPU object is made here: the first beginFrame makes them. It draws the core's programs.
export function create(
	this typeof Renderer,
	context: DrawContext,
): Result<Renderer, RendererError> {
	return Renderer.createDrawing(context, Preset.Core);
}

// The same, drawing its materials' programs in `preset`: a preset's.
export function createDrawing(
	this typeof Renderer,
	context: DrawContext,
	preset: Preset,
): Result<Renderer, RendererError> {
	context.requireOpen("Renderer.createDrawing");
	const blocks: Vec<int32> =
		[VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH, FRAME_UNIFORM_LENGTH, FRAME_UNIFORM_LENGTH];
	if (!context.uniforms.fits(blocks).ok) {
		return Result.err(RendererError.UniformPoolFull);
	}
	const cameraBlock: UniformBlock =
		reserveOwned(context, VERTEX_UNIFORM_SLOT, VERTEX_UNIFORM_LENGTH);
	const lightBlock: UniformBlock =
		reserveOwned(context, LIGHT_UNIFORM_SLOT, LIGHT_UNIFORM_LENGTH);
	const frameBlock: UniformBlock =
		reserveOwned(context, FRAME_UNIFORM_SLOT, FRAME_UNIFORM_LENGTH);
	const lateFrameBlock: UniformBlock =
		reserveOwned(context, FRAME_UNIFORM_SLOT, FRAME_UNIFORM_LENGTH);
	const screen: Result<MeshId, MeshUploadError> = addMesh(context, screenMesh(NO_BUFFER));
	if (!screen.ok) { unreachable; }
	return Result.ok({
		context: context,
		opaque: PassList.forPhase(Phase.Opaque),
		opaqueBins: PassList.forPhase(Phase.Opaque),
		alpha: PassList.forPhase(Phase.Alpha),
		additive: PassList.forPhase(Phase.Additive),
		decal: PassList.forPhase(Phase.Decal),
		decalAfterToneMap: PassList.forPhase(Phase.DecalAfterToneMap),
		beforeToneMap: PassList.forPhase(Phase.BeforeToneMap),
		afterToneMap: PassList.forPhase(Phase.AfterToneMap),
		overlay: PassList.forPhase(Phase.Overlay),
		softParticles: false,
		cameraBlock: cameraBlock,
		lightBlock: lightBlock,
		frameBlock: frameBlock,
		sceneGlobals: [cameraBlock, lightBlock, frameBlock],
		lateFrameBlock: lateFrameBlock,
		lateGlobals: [cameraBlock, lightBlock, lateFrameBlock],
		lateFrameValues: new Array(FRAME_UNIFORM_LENGTH),
		time: 0.0,
		elapsedTime: 0.0,
		timeWrap: 0.0,
		exposure: 0.0,
		toneMode: ToneMode.Linear,
		fog: null,
		linearOutput: false,
		normalMrt: false,
		reflected: false,
		frameValues: new Array(FRAME_UNIFORM_LENGTH),
		cameraPosition: null,
		cameraView: null,
		occluded: false,
		occlusion: NO_VIEW,
		clusters: ClusterFrame.create(ClusterConfig.defaults()),
		lightValues: new Array(LIGHT_UNIFORM_LENGTH),
		cookie: NO_TEXTURE,
		readsTime: false,
		preset: preset,
		drawn: [],
		cullTrusted: [],
		frameCulls: null,
		opaqueRuns: null,
		resident: ResidentRows.empty(),
		pairs: [],
		shadow: null,
		spotShadow: null,
		cubeShadow: null,
		depthStencil: false,
		reversedDepth: false,
		cameraValues: new Array(VERTEX_UNIFORM_LENGTH),
		environment: null,
		blackCube: NO_IMAGE,
		blackCubeView: NO_VIEW,
		blackCubeSampler: NO_SAMPLER,
		clearTexel: NO_IMAGE,
		clearTexelView: NO_VIEW,
		screenMesh: screen.value,
		generation: 0,
		adoptPending: false,
		changed: true,
		prepared: false,
		preparedFrame: 0,
		kept: false,
		culledCount: 0,
		meshLodScale: 1.0,
		closed: false,
	});
}

export function closeRenderer(renderer: Renderer): void {
	if (renderer.closed) { stopOnClosed("closeRenderer"); }
	if (passState() != PassState.None) { stop("closeRenderer with a pass open; endPass ends it"); }
	const context: DrawContext = renderer.context;
	if (!context.hasMesh(renderer.screenMesh)) { stopOnLostScreenMesh(context, renderer); }
	const screen: int32 = renderer.screenMesh.index;
	const buffer: BufferId = context.meshes[screen].vertexBuffer;
	if (buffer != NO_BUFFER && renderer.generation == contextGeneration()) {
		destroyBuffer(buffer);
	}
	closeStandIns(renderer);
	closeClusterFrame(renderer.clusters);
	releaseResidentRows(renderer.resident);
	context.meshes[screen].vertexBuffer = NO_BUFFER;
	const released: Result<int32, HandleError> = releaseMesh(context, renderer.screenMesh);
	if (!released.ok) { stopOnLostScreenMesh(context, renderer); }
	const camera: Result<int32, UniformError> = disownRange(context.uniforms, renderer.cameraBlock);
	const light: Result<int32, UniformError> = disownRange(context.uniforms, renderer.lightBlock);
	const frame: Result<int32, UniformError> = disownRange(context.uniforms, renderer.frameBlock);
	const late: Result<int32, UniformError> =
		disownRange(context.uniforms, renderer.lateFrameBlock);
	if (!camera.ok || !light.ok || !frame.ok || !late.ok) {
		stop("closeRenderer found a block of its own already given back");
	}
	renderer.closed = true;
}

function stopOnLostScreenMesh(context: DrawContext, renderer: Renderer): void {
	const holders: int32 = context.meshHolders[renderer.screenMesh.index];
	stop(`closeRenderer found its screen mesh released (${holders} holders)`);
}
