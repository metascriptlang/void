import {
	BreakReason, COMMAND_FLOATS, NO_EFFECT, CMD_BREAK, CMD_BLEND, CMD_SAMPLER, CMD_EFFECT,
	CMD_SHADER, CMD_SHADER_BLOCK, NO_SHADER, DrawContext2D, currentContext, commandHomography,
	Pipeline, NO_CLIP, NO_MASK, PaintIndex, maskClipAt, scopeRow, pipelineAt, runOffset,
	commandView,
} from "../displayList";
import { identityHomography } from "../homography";
import { BlendMode } from "../../gpu/state";
import { restoreEffect } from "./effects";
import { clipping, clipOf } from "./clip";

export function paintIndex(): PaintIndex {
	const ctx: DrawContext2D = currentContext();
	const l: DrawContext2D = ctx;
	return {
		commands: l.commandTotal,
		effects: l.effectTotal,
		blocks: l.blockTotal,
		points: l.pointTotal,
		vertices: l.vertexTotal,
		uiInstances: l.uiInstanceTotal,
		spriteInstances: l.spriteInstanceTotal,
		runOpen: ctx.runOpen,
		runStart: ctx.runStart,
		pipeline: ctx.curPipeline,
		reason: ctx.runReason,
		view: ctx.curView,
		blend: ctx.curBlend,
		sampler: ctx.curSampler,
		effect: ctx.curEffect,
		shader: ctx.curShader,
		block: ctx.curBlock,
		mask: clipping(ctx) ? ctx.maskIndices[ctx.clipDepth - 1] : NO_MASK,
		scope: l.scopeNow,
	};
}

export function resumePaint(p: PaintIndex): void {
	const ctx: DrawContext2D = currentContext();
	const l: DrawContext2D = currentContext();
	l.commandTotal = p.commands;
	l.effectTotal = p.effects;
	l.blockTotal = p.blocks;
	l.pointTotal = p.points;
	l.vertexTotal = p.vertices;
	l.uiInstanceTotal = p.uiInstances;
	l.spriteInstanceTotal = p.spriteInstances;
	ctx.runOpen = p.runOpen;
	ctx.runStart = p.runStart;
	ctx.curPipeline = p.pipeline;
	ctx.runReason = p.reason;
	ctx.curView = p.view;
	ctx.curBlend = p.blend;
	ctx.curSampler = p.sampler;
	restoreEffect(p.effect);
	ctx.curShader = p.shader;
	ctx.curBlock = p.block;
	ctx.curHomography = identityHomography();
	l.scopeNow = p.scope;
	ctx.originX = 0.0;
	ctx.originY = 0.0;
	if (p.mask == NO_MASK) {
		ctx.clipDepth = 0;
		l.clip = NO_CLIP;
		return;
	}
	ctx.clipStack[0] = maskClipAt(p.mask);
	ctx.maskIndices[0] = p.mask;
	ctx.clipDepth = 1;
	l.clip = clipOf(ctx.clipStack[0]);
}

function streamOf(p: PaintIndex, pipeline: Pipeline): int32 {
	return match (pipeline) {
		Pipeline.Sprite => p.spriteInstances,
		Pipeline.Ui => p.uiInstances,
		Pipeline.Vertex => p.vertices,
	};
}

export function continuesLike(old: DrawContext2D, start: PaintIndex, end: PaintIndex): boolean {
	const ctx: DrawContext2D = currentContext();
	if (start.effect != NO_EFFECT || end.effect != NO_EFFECT || ctx.curEffect != NO_EFFECT) {
		return false;
	}
	if (start.shader != NO_SHADER || end.shader != NO_SHADER || ctx.curShader != NO_SHADER) {
		return false;
	}
	if (start.commands != end.commands || start.effects != end.effects ||
			start.blocks != end.blocks) {
		return false;
	}
	if (ctx.runOpen != start.runOpen || ctx.curPipeline != start.pipeline ||
			ctx.curView != start.view) {
		return false;
	}
	if (ctx.curBlend != start.blend || ctx.curSampler != start.sampler) { return false; }
	const l: DrawContext2D = currentContext();
	const cursor: int32 = match (ctx.curPipeline) {
		Pipeline.Sprite => l.spriteInstanceTotal,
		Pipeline.Ui => l.uiInstanceTotal,
		Pipeline.Vertex => l.vertexTotal,
	};
	const emptyThen: boolean = start.runStart == streamOf(start, start.pipeline);
	if ((ctx.runStart == cursor) != emptyThen) { return false; }
	if (scopeRow(l, l.scopeNow) != scopeRow(old, start.scope)) { return false; }
	const maskNow: int32 = clipping(ctx) ? ctx.maskIndices[ctx.clipDepth - 1] : NO_MASK;
	if (maskNow == NO_MASK || start.mask == NO_MASK) { return maskNow == start.mask; }
	return ctx.clipStack[ctx.clipDepth - 1] == old.masks[start.mask];
}

export function carried(pi: PaintIndex, first: PaintIndex, at: PaintIndex): PaintIndex {
	const reopened: boolean = pi.pipeline != first.pipeline || pi.runStart != first.runStart ||
		pi.reason != first.reason;
	return {
		commands: pi.commands - first.commands + at.commands,
		effects: pi.effects - first.effects + at.effects,
		blocks: pi.blocks - first.blocks + at.blocks,
		points: pi.points - first.points + at.points,
		vertices: pi.vertices - first.vertices + at.vertices,
		uiInstances: pi.uiInstances - first.uiInstances + at.uiInstances,
		spriteInstances: pi.spriteInstances - first.spriteInstances + at.spriteInstances,
		runOpen: pi.runOpen,
		runStart: reopened
			? pi.runStart - streamOf(first, pi.pipeline) + streamOf(at, pi.pipeline)
			: at.runStart,
		pipeline: pi.pipeline,
		reason: reopened ? pi.reason : at.reason,
		view: pi.view,
		blend: pi.blend,
		sampler: pi.sampler,
		effect: pi.effect,
		shader: pi.shader,
		block: pi.block,
		mask: at.mask,
		scope: at.scope,
	};
}

export function continueAfter(start: PaintIndex, end: PaintIndex, at: PaintIndex): void {
	const ctx: DrawContext2D = currentContext();
	const reopened: boolean = end.pipeline != start.pipeline || end.runStart != start.runStart ||
		end.reason != start.reason;
	ctx.runOpen = end.runOpen;
	ctx.curPipeline = end.pipeline;
	ctx.curView = end.view;
	ctx.curBlend = end.blend;
	ctx.curSampler = end.sampler;
	if (reopened) {
		ctx.runStart = end.runStart - streamOf(start, end.pipeline) + streamOf(at, end.pipeline);
		ctx.runReason = end.reason;
	}
}

export function reopenLast(): void {
	const ctx: DrawContext2D = currentContext();
	const l: DrawContext2D = currentContext();
	const last: int32 = l.commandTotal - 1;
	const base: int32 = last * COMMAND_FLOATS;
	ctx.curPipeline = pipelineAt(l.commands, base);
	ctx.curView = commandView(last);
	ctx.curBlend = ((l.commands[base + CMD_BLEND] as int32) as BlendMode);
	ctx.curSampler = l.commands[base + CMD_SAMPLER] as int32;
	restoreEffect(l.commands[base + CMD_EFFECT] as int32);
	ctx.curShader = l.commands[base + CMD_SHADER] as int32;
	ctx.curBlock = l.commands[base + CMD_SHADER_BLOCK] as int32;
	ctx.curHomography = commandHomography(l.commands, base);
	ctx.runReason = (l.commands[base + CMD_BREAK] as int32) as BreakReason;
	ctx.runStart = runOffset(l.commands, base);
	ctx.runOpen = true;
	l.commandTotal = last;
}

export function endPatch(end: PaintIndex): void {
	const ctx: DrawContext2D = currentContext();
	resumePaint(end);
	ctx.runOpen = false;
}
