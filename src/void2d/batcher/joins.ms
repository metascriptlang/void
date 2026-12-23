import {
	CMD_KIND, commandViewOf, CMD_PIPELINE, CMD_INSTANCE_OFFSET, CMD_INSTANCE_COUNT, COMMAND_FLOATS,
} from "../commandFields";
import { CommandKind, Pipeline, spriteRunsJoin } from "../displayList";
import { SPRITE_MULTI_SLOTS } from "../shader2d";
import { fail, field, sampledTarget } from "./command";
import { device } from "./deviceResources";
import { JoinPlan, replay } from "./input";

export function replayView(cmd: Readonly<Span<float32>>): uint32 {
	const view: uint32 = commandViewOf(cmd);
	return view == 0 ? device.whiteView : view;
}

function slotIn(views: Readonly<Span<uint32>>, from: int32, view: uint32): int32 {
	for (let k: int32 = from; k < (views.length as int32); k++) {
		if (views[k] == view) { return k - from; }
	}
	return -1;
}

function isSpriteDraw(cmd: Readonly<Span<float32>>): boolean {
	return field(cmd, CMD_KIND) == (CommandKind.Draw as int32) &&
		field(cmd, CMD_PIPELINE) == (Pipeline.Sprite as int32);
}

// Fills `plan` for `count` commands and writes each joined instance's slot into replay.slots,
// which holds one float per instance of the sprite stream; an instance drawn alone keeps whatever
// its float held, because only spriteMulti reads the stream.
function planJoins(
	cmds: Readonly<Span<float32>>, count: int32, plan: JoinPlan, sprites: int32,
): void {
	plan.end.length = 0;
	plan.tableAt.length = 0;
	plan.tableCount.length = 0;
	plan.views.length = 0;
	plan.joined = 0;
	let i: int32 = 0;
	while (i < count) {
		let j: int32 = i;
		const at: int32 = plan.views.length as int32;
		if (isSpriteDraw(cmds[i * COMMAND_FLOATS..(i + 1) * COMMAND_FLOATS])) {
			const first: uint32 = replayView(cmds[i * COMMAND_FLOATS..(i + 1) * COMMAND_FLOATS]);
			const flipped: boolean = sampledTarget(first);
			plan.views.push(first);
			while (
				j + 1 < count && spriteRunsJoin(cmds, j * COMMAND_FLOATS, (j + 1) * COMMAND_FLOATS)
			) {
				const next: uint32 = replayView(
					cmds[(j + 1) * COMMAND_FLOATS..(j + 2) * COMMAND_FLOATS],
				);
				if (sampledTarget(next) != flipped) { break; }
				if (slotIn(plan.views, at, next) < 0) {
					if ((plan.views.length as int32) - at == SPRITE_MULTI_SLOTS) { break; }
					plan.views.push(next);
				}
				j++;
			}
			if (j == i) { plan.views.length = at; }
		}
		const n: int32 = (plan.views.length as int32) - at;
		for (let c: int32 = i; c <= j; c++) {
			plan.end.push(j);
			plan.tableAt.push(at);
			plan.tableCount.push(n);
			if (n == 0) { continue; }
			const cmd: Readonly<Span<float32>> = cmds[c * COMMAND_FLOATS..(c + 1) * COMMAND_FLOATS];
			const offset: int32 = field(cmd, CMD_INSTANCE_OFFSET);
			const instances: int32 = field(cmd, CMD_INSTANCE_COUNT);
			if (offset < 0 || offset + instances > sprites) {
				fail(
					`void2d: sprite run ${c} reads instances ${offset}..${offset + instances} ` +
					`of ${sprites}`,
				);
			}
			while ((replay.slots.length as int32) < sprites) { replay.slots.push(0.0); }
			const slot: float32 = slotIn(plan.views, at, replayView(cmd)) as float32;
			for (let k: int32 = offset; k < offset + instances; k++) { replay.slots[k] = slot; }
			plan.joined += instances;
		}
		i = j + 1;
	}
}

export function planFrame(
	screen: Readonly<Span<float32>>, screenCount: int32,
	targets: Readonly<Span<float32>>, targetCount: int32, sprites: int32,
): int64 {
	planJoins(screen, screenCount, replay.pendingPlan, sprites);
	planJoins(targets, targetCount, replay.targetPlan, sprites);
	replay.sources.slot = 0;
	replay.sources.slotBase = 0;
	return replay.pendingPlan.joined + replay.targetPlan.joined > 0 ? (sprites as int64) * 4 : 0;
}
