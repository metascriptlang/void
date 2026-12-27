import { BlendMode } from "../../gpu/state";
import { zeroFlags } from "../zeros";
import { DrawCommand, RoundClip } from "./records";
import { activeContext } from "./context";
import { scopeDeep } from "./scopes";

export enum Program2D {
	Vertex,
	Sprite,
	Ui,
	Blur,
	SpriteMulti,
	VertexPlain,
	SpritePlain,
	UiPlain,
	SpriteMultiPlain,
	VertexProjective,
	BoxInside,
}

export const PROGRAMS_2D: int32 = (Program2D.BoxInside as int32) + 1;
export const BLEND_MODES: int32 = (BlendMode.Min as int32) + 1;
// A draw goes to the screen, to a render target, to the screen at a node's depth, or to a screen whose
// covering boxes are drawn already.
export const PIPELINE_TARGETS: int32 = 4;
export const DEEP_SCREEN: int32 = 2;
export const COVERED_SCREEN: int32 = 3;
export const PIPELINE_SLOTS: int32 = PROGRAMS_2D * PIPELINE_TARGETS * BLEND_MODES;

export let wantedPipelines: Vec<boolean> = zeroFlags(PIPELINE_SLOTS);

export function pipelineSlot(program: int32, target: int32, blend: int32): int32 {
	return (program * PIPELINE_TARGETS + target) * BLEND_MODES + blend;
}

export function shaderPipelineSlot(
	shader: int32, program: int32, target: int32, blend: int32,
): int32 {
	return shader * PIPELINE_SLOTS + pipelineSlot(program, target, blend);
}

export function commandPipelineSlot(
	program: int32, cmd: DrawCommand, target: int32,
): int32 {
	return shaderPipelineSlot(
		cmd.shader, commandProgram(program, cmd), target, cmd.blend as int32,
	);
}

export function wantedPipelineSlots(): int32 { return wantedPipelines.length as int32; }

export function pipelineWanted(slot: int32): boolean { return wantedPipelines[slot]; }

export function wantPipelineSlot(slot: int32): void {
	while ((wantedPipelines.length as int32) <= slot) { wantedPipelines.push(false); }
	wantedPipelines[slot] = true;
}

export function commandTarget(cmd: DrawCommand): int32 {
	if (cmd.targetScale != 0.0) { return 1; }
	return scopeDeep(cmd.scope) ? DEEP_SCREEN : 0;
}

export function wantPipeline(program: Program2D, command: int32): void {
	const cmd: DrawCommand = activeContext.commands[command];
	wantPipelineSlot(commandPipelineSlot(program as int32, cmd, commandTarget(cmd)));
}

// A draw whose clip radii are all zero has no rounded mask, so it takes the program without the
// rounded clip. The radii are the command's own, so a switch between the two programs happens
// only where the clip already differs and breaks the run.
export function commandProgram(program: int32, cmd: DrawCommand): int32 {
	if (program == (Program2D.Vertex as int32) && commandProjective(cmd)) {
		return Program2D.VertexProjective as int32;
	}
	const r: RoundClip = cmd.clip.round;
	if (r.topLeft > 0.0 || r.topRight > 0.0 || r.bottomRight > 0.0 || r.bottomLeft > 0.0) {
		return program;
	}
	return match (program as Program2D) {
		Program2D.Vertex => Program2D.VertexPlain as int32,
		Program2D.Sprite => Program2D.SpritePlain as int32,
		Program2D.Ui => Program2D.UiPlain as int32,
		Program2D.SpriteMulti => Program2D.SpriteMultiPlain as int32,
		Program2D.Blur => program,
		Program2D.VertexPlain => program,
		Program2D.SpritePlain => program,
		Program2D.UiPlain => program,
		Program2D.SpriteMultiPlain => program,
		Program2D.VertexProjective => program,
		Program2D.BoxInside => program,
	};
}

export function commandProjective(cmd: DrawCommand): boolean {
	return cmd.homography.g != 0.0 || cmd.homography.h != 0.0;
}
