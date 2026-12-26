import { doorDraw } from "../../gpu/doorGpu.ms";
import { DrawCommand, Program2D, commandProgram } from "../displayList";
import { deviceScaleOf } from "../coverage";
import { zeroFloats } from "../zeros";
import { vec4f } from "../../shader/std";
import { uniformSize, writeUniform } from "../../shader/uniform";
import { SpriteParams } from "../shader2d";
import { frame } from "./frame";
import { fail, premultipliedSource } from "./command";
import { commandPipeline, device } from "./deviceResources";
import { RecordedFrame, ReplayPass, ReplaySources, replay } from "./input";
import {
	applyParams, applyRunBindings, applyShaderBlock, bindTable, drawsLikeLast, ensureScissor,
	keepDrawn, pipelineChanged, startBindings,
} from "./bound";
import { clipLanes, flag } from "./uniforms";
import { ImageViewId, NO_BUFFER } from "../../gpu/handles";

when (voidProfiler) {
	import { coverSpriteRun } from "./covered";
}

const PROGRAM_SPRITE: int32 = Program2D.Sprite as int32;
const PROGRAM_SPRITE_MULTI: int32 = Program2D.SpriteMulti as int32;
const SPRITE_PARAMS_FLOATS: int32 = uniformSize<SpriteParams>() / 4;
const spriteParams: float32[] = zeroFloats(SPRITE_PARAMS_FLOATS);
const lastSpriteParams: float32[] = zeroFloats(SPRITE_PARAMS_FLOATS);

export function drawSpriteRun(
	cmd: DrawCommand, pass: ReplayPass, view: ImageViewId, data: RecordedFrame,
): void {
	const count: int32 = cmd.count;
	if (count <= 0) { return; }
	const program: int32 = commandProgram(PROGRAM_SPRITE, cmd);
	pipelineChanged(commandPipeline(cmd, program, pass));
	const from: ReplaySources = replay.sources;
	startBindings(device.unitQuad, 0, from.sprite, from.spriteBase, device.unitQuadIndices);
	applyRunBindings(cmd, program, view, data.blocks);
	drawSprites(cmd, program, pass, view, count, data);
	when (voidProfiler) { coverSpriteRun(cmd, count, pass, data); }
}

// Commands first..last of `commands` as one spriteMulti draw over `views`, the group's table.
export function drawSpriteGroup(
	commands: Readonly<Span<DrawCommand>>, first: int32, last: int32,
	views: Readonly<Span<ImageViewId>>, pass: ReplayPass, data: RecordedFrame,
): void {
	const cmd: DrawCommand = commands[first];
	let count: int32 = 0;
	for (let c: int32 = first; c <= last; c++) {
		count += commands[c].count;
	}
	if (count <= 0) { return; }
	const from: ReplaySources = replay.sources;
	if (from.slot == NO_BUFFER) {
		fail("void2d: a joined sprite run reached the replay with no slot stream");
	}
	const program: int32 = commandProgram(PROGRAM_SPRITE_MULTI, cmd);
	pipelineChanged(commandPipeline(cmd, program, pass));
	startBindings(from.slot, from.slotBase, from.sprite, from.spriteBase, NO_BUFFER);
	bindTable(views);
	applyRunBindings(cmd, program, views[0], data.blocks);
	drawSprites(cmd, program, pass, views[0], count, data);
	when (voidProfiler) {
		for (let c: int32 = first; c <= last; c++) {
			coverSpriteRun(commands[c], commands[c].count, pass, data);
		}
	}
}

function drawSprites(
	cmd: DrawCommand, program: int32, pass: ReplayPass, view: ImageViewId, count: int32,
	data: RecordedFrame,
): void {
	ensureScissor(cmd, pass, data);
	if (!drawsLikeLast(cmd, view)) {
		applySpriteParams(cmd, pass, view, data);
		keepDrawn(cmd, view);
	}
	applyShaderBlock(cmd, program, data.blocks);
	doorDraw(0, 6, count, cmd.first);
	frame.draws++;
}

function applySpriteParams(
	cmd: DrawCommand, pass: ReplayPass, view: ImageViewId, data: RecordedFrame,
): void {
	const params: SpriteParams = {
		viewport: vec4f(pass.width, pass.height, 0.0, flag(premultipliedSource(cmd))),
		...clipLanes(cmd, deviceScaleOf(cmd, frame.dpiScale), data),
	};
	writeUniform<SpriteParams>(spriteParams, 0, params);
	applyParams(spriteParams, lastSpriteParams);
}
