import { Homography2D, identityHomography } from "../homography";
import { BlendMode } from "../../gpu/state";
import { zeroFlags } from "../zeros";
import { CMD_BLEND, CMD_SHADER, CMD_CLIP_RADII, CMD_HOMOGRAPHY } from "../commandFields";
import { activeContext } from "./context";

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
}

export const PROGRAMS_2D: int32 = (Program2D.VertexProjective as int32) + 1;
export const BLEND_MODES: int32 = (BlendMode.Min as int32) + 1;
export const PIPELINE_SLOTS: int32 = PROGRAMS_2D * 2 * BLEND_MODES;

export let wantedPipelines: Vec<boolean> = zeroFlags(PIPELINE_SLOTS);

export function pipelineSlot(program: int32, target: int32, blend: int32): int32 {
	return (program * 2 + target) * BLEND_MODES + blend;
}

export function shaderPipelineSlot(
	shader: int32, program: int32, target: int32, blend: int32,
): int32 {
	return shader * PIPELINE_SLOTS + pipelineSlot(program, target, blend);
}

export function commandPipelineSlot(
	program: int32, cmds: Readonly<Span<float32>>, base: int32, target: int32,
): int32 {
	return shaderPipelineSlot(cmds[base + CMD_SHADER] as int32,
		commandProgram(program, cmds, base), target, cmds[base + CMD_BLEND] as int32);
}

export function wantedPipelineSlots(): int32 { return wantedPipelines.length as int32; }

export function pipelineWanted(slot: int32): boolean { return wantedPipelines[slot]; }

export function wantPipelineSlot(slot: int32): void {
	while ((wantedPipelines.length as int32) <= slot) { wantedPipelines.push(false); }
	wantedPipelines[slot] = true;
}

export function wantPipeline(program: Program2D, base: int32): void {
	const target: int32 = activeContext.renderTargetScale != 0.0 ? 1 : 0;
	wantPipelineSlot(commandPipelineSlot(program as int32, activeContext.commands, base, target));
}

// A draw whose clip radii are all zero has no rounded mask, so it takes the program without the
// rounded clip. The radii are the command's own, so a switch between the two programs happens
// only where the clip already differs and breaks the run.
export function commandProgram(program: int32, cmds: Readonly<Span<float32>>, base: int32): int32 {
	if (program == (Program2D.Vertex as int32) && commandProjective(cmds, base)) {
		return Program2D.VertexProjective as int32;
	}
	const r: int32 = base + CMD_CLIP_RADII;
	if (cmds[r] > 0.0 || cmds[r + 1] > 0.0 || cmds[r + 2] > 0.0 || cmds[r + 3] > 0.0) {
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
	};
}

export function commandProjective(cmds: Readonly<Span<float32>>, base: int32): boolean {
	return cmds[base + CMD_HOMOGRAPHY + 6] != 0.0 || cmds[base + CMD_HOMOGRAPHY + 7] != 0.0;
}

export function commandHomography(cmds: Readonly<Span<float32>>, base: int32): Homography2D {
	if (!commandProjective(cmds, base)) { return identityHomography(); }
	const at: int32 = base + CMD_HOMOGRAPHY;
	return {
		a: cmds[at], b: cmds[at + 1], c: cmds[at + 2], d: cmds[at + 3], tx: cmds[at + 4],
		ty: cmds[at + 5], g: cmds[at + 6], h: cmds[at + 7], i: cmds[at + 8],
	};
}
