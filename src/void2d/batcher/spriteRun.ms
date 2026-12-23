import { doorDraw } from "../../gpu/doorGpu.ms";
import {
	CMD_INSTANCE_OFFSET, CMD_INSTANCE_COUNT, CMD_CLIP_U_X, CMD_CLIP_ROUND_U, COMMAND_FLOATS,
} from "../commandFields";
import { Program2D, commandProgram } from "../displayList";
import { deviceScaleOf, scopeAt } from "../coverage";
import { zeroFloats } from "../zeros";
import { vec4f } from "../../shader/std";
import { uniformSize, writeUniform } from "../../shader/uniform";
import { SpriteParams } from "../shader2d";
import { frame } from "./frame";
import { fail, field, premultipliedSource, sampledTarget } from "./command";
import { device, commandPipeline } from "./deviceResources";
import { ReplaySources, JoinPlan, replay } from "./input";
import {
	applyShaderBlock, ensureScissor, startBindings, bindTable, applyRunBindings, pipelineChanged,
	applyParams, drawsLikeLast, keepDrawn,
} from "./bound";
import { flag, vec4At, scaledVec4At, shiftOf } from "./uniforms";

when (voidProfiler) {
	import { covered, coverSpriteRun } from "./covered";
}

const PROGRAM_SPRITE: int32 = Program2D.Sprite as int32;
const PROGRAM_SPRITE_MULTI: int32 = Program2D.SpriteMulti as int32;
const SPRITE_PARAMS_FLOATS: int32 = uniformSize<SpriteParams>() / 4;
const spriteParams: float32[] = zeroFloats(SPRITE_PARAMS_FLOATS);
const lastSpriteParams: float32[] = zeroFloats(SPRITE_PARAMS_FLOATS);

export function drawSpriteRun(
	cmd: Readonly<Span<float32>>, blend: int32, rt: boolean, view: uint32, fbW: float32,
	fbH: float32, scopes: Readonly<Span<float32>>, scopeCount: int32,
	cpuSprites: Readonly<Span<float32>>, blocks: Readonly<Span<float32>>,
): void {
	const count: int32 = field(cmd, CMD_INSTANCE_COUNT);
	if (count <= 0) { return; }
	const program: int32 = commandProgram(PROGRAM_SPRITE, cmd, 0);
	pipelineChanged(commandPipeline(cmd, program, rt, blend));
	const from: ReplaySources = replay.sources;
	startBindings(device.unitQuad, 0, from.sprite, from.spriteBase, device.unitQuadIndices);
	applyRunBindings(cmd, program, view, blocks);
	applySpriteState(cmd, view, fbW, fbH, scopes, scopeCount);
	applyShaderBlock(cmd, program, blocks);
	doorDraw(0, 6, count, field(cmd, CMD_INSTANCE_OFFSET));
	frame.draws++;
	when (voidProfiler) {
		covered.spriteInstances += count;
		coverSpriteRun(cmd, count, blend, fbW, fbH, scopes, scopeCount, cpuSprites);
	}
}

// Commands first..last of `commands` as one spriteMulti draw over `plan`'s views at `at`, the
// group's table; unused slots repeat its first view, because every slot the program declares is
// bound.
export function drawSpriteGroup(
	commands: Readonly<Span<float32>>, first: int32, last: int32, plan: JoinPlan, at: int32,
	blend: int32, rt: boolean, fbW: float32, fbH: float32, scopes: Readonly<Span<float32>>,
	scopeCount: int32, cpuSprites: Readonly<Span<float32>>, blocks: Readonly<Span<float32>>,
): void {
	const cmd: Readonly<Span<float32>> = commands[first * COMMAND_FLOATS..(first + 1) * COMMAND_FLOATS];
	const offset: int32 = field(cmd, CMD_INSTANCE_OFFSET);
	let count: int32 = 0;
	for (let c: int32 = first; c <= last; c++) {
		count += field(commands[c * COMMAND_FLOATS..(c + 1) * COMMAND_FLOATS], CMD_INSTANCE_COUNT);
	}
	if (count <= 0) { return; }
	const from: ReplaySources = replay.sources;
	if (from.slot == 0) { fail("void2d: a joined sprite run reached the replay with no slot stream"); }
	const program: int32 = commandProgram(PROGRAM_SPRITE_MULTI, cmd, 0);
	pipelineChanged(commandPipeline(cmd, program, rt, blend));
	startBindings(from.slot, from.slotBase, from.sprite, from.spriteBase, 0);
	const table: int32 = plan.tableAt[at];
	bindTable(plan.views[table..table + plan.tableCount[at]]);
	applyRunBindings(cmd, program, plan.views[table], blocks);
	applySpriteState(cmd, plan.views[table], fbW, fbH, scopes, scopeCount);
	applyShaderBlock(cmd, program, blocks);
	doorDraw(0, 6, count, offset);
	frame.draws++;
	when (voidProfiler) {
		covered.spriteInstances += count;
		for (let c: int32 = first; c <= last; c++) {
			const member: Readonly<Span<float32>> = commands[c * COMMAND_FLOATS..(c + 1) * COMMAND_FLOATS];
			coverSpriteRun(member, field(member, CMD_INSTANCE_COUNT), blend, fbW, fbH, scopes,
				scopeCount, cpuSprites);
		}
	}
}

function applySpriteState(
	cmd: Readonly<Span<float32>>, view: uint32, fbW: float32, fbH: float32,
	scopes: Readonly<Span<float32>>, scopeCount: int32,
): void {
	ensureScissor(cmd, scopes, scopeCount, fbW, fbH);
	if (drawsLikeLast(cmd, view)) { return; }
	const scale: float32 = deviceScaleOf(cmd, frame.dpiScale);
	const params: SpriteParams = {
		viewport: vec4f(
			fbW, fbH, flag(sampledTarget(view) && !device.originTopLeft),
			flag(premultipliedSource(cmd)),
		),
		clipU: vec4At(cmd, CMD_CLIP_U_X),
		clipV: vec4At(cmd, CMD_CLIP_U_X + 4),
		clipRoundU: scaledVec4At(cmd, CMD_CLIP_ROUND_U, scale),
		clipRoundV: scaledVec4At(cmd, CMD_CLIP_ROUND_U + 4, scale),
		clipRadii: scaledVec4At(cmd, CMD_CLIP_ROUND_U + 8, scale),
		shift: shiftOf(scopes, scopeAt(cmd, scopeCount, scopes.length > 0)),
	};
	writeUniform<SpriteParams>(spriteParams, 0, params);
	applyParams(spriteParams, lastSpriteParams);
	keepDrawn(cmd, view);
}
