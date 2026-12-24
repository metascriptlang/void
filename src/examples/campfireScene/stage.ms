import { MATERIAL_UNIFORM_LENGTH, BILLBOARD_UNIFORM_LENGTH } from "../../void3d/gpu3d";
import { DrawContext } from "../../void3d/draw";
import {
	PixelArtRenderer,
	PixelArtSettings,
	PixelArtError,
	PixelArtLook,
	PIXEL_ART_UNIFORM_LENGTH,
} from "../../void3d/pixelArtRenderer";
import {
	ForwardRenderer,
	ForwardError,
	FORWARD_UNIFORM_LENGTH,
} from "../../void3d/forwardRenderer";
import { Scene3D } from "../../void3d/scene";

export enum CampfireError {
	SetupRefused,
	ViewRefused,
	CameraRefused,
	SceneStepFailed,
	ForwardFrameRefused,
	PixelArtFrameRefused,
}

export function reported(error: CampfireError, why: string): CampfireError {
	console.log(`campfire: ${why}`);
	return error;
}

export function bailedAt(step: string): CampfireError {
	return reported(CampfireError.SetupRefused, `setupDraws bailed at ${step}`);
}

export function stepFailed(why: string): CampfireError {
	return reported(CampfireError.SceneStepFailed, why);
}

// The pool holds both renderers' blocks plus this scene's material blocks: one for the lit
// material, one for the ground's own lit material when it is greyed, and a billboard block each
// for the grass and the flame.
const MATERIAL_POOL_LENGTH: int32 = 2 * MATERIAL_UNIFORM_LENGTH + 2 * BILLBOARD_UNIFORM_LENGTH;

// The spike's look: outline and fog tuned on the campfire, palette off.
export const CAMPFIRE_LOOK: PixelArtLook = {
	background: { x: 0.02, y: 0.02, z: 0.06, w: 0.0 },
	outline: {
		depthThreshold: 0.006,
		normalThreshold: 0.6,
		depthShade: 0.55,
		normalShade: 1.35,
	},
	fog: {
		start: 0.5,
		end: 0.8,
		strength: 0.85,
		color: { x: 0.02, y: 0.02, z: 0.07, w: 0.0 },
	},
	saturation: 0.0,
};

export const context: DrawContext = DrawContext.withUniformCapacity(
	PIXEL_ART_UNIFORM_LENGTH + FORWARD_UNIFORM_LENGTH + MATERIAL_POOL_LENGTH,
);

export const renderer: PixelArtRenderer = createRenderer();
export const forward: ForwardRenderer = createForward();
export const tree: Scene3D = Scene3D.create(context);

// The pool is sized for exactly the renderer's blocks, so create cannot fail.
function createRenderer(): PixelArtRenderer {
	const created: Result<PixelArtRenderer, PixelArtError> = PixelArtRenderer.create(
		context,
		PixelArtSettings.full(),
		CAMPFIRE_LOOK,
	);
	if (created.ok) { return created.value; }
	unreachable;
}

// The pool is sized for the core's blocks too, so create cannot fail.
function createForward(): ForwardRenderer {
	const created: Result<ForwardRenderer, ForwardError> =
		ForwardRenderer.create(context, CAMPFIRE_LOOK.background);
	if (created.ok) { return created.value; }
	unreachable;
}
