import {
	NodeRef, Scene2D, addChild, at, clearChanges, clearDepth, scrollTo, setDepth, setFilter, setNoOverlap,
} from "../void2d/node";
import { add, paint } from "../void2d/scene";
import { refreshScopes } from "../void2d/render";
import { frameEnd } from "../void2d/draw";
import {
	CommandKind, DEEP_SCREEN, DrawContext2D, commandTarget, resolveScopes,
} from "../void2d/displayList";
import { CMD_KIND, CMD_SCOPE, COMMAND_FLOATS, SCOPE_DEEP, SCOPE_DEPTH, SCOPE_FLOATS } from "../void2d/commandFields";
import { FrameSize, openingFill } from "../void2d/openingFill";
import { Color, blurFilter, rgba } from "../void2d/types";

const INK: Color = rgba(0.1, 0.2, 0.3, 1.0);
const FLAT: float32 = -1.0;
const WRONG: float32 = -2.0;

function frame(s: Scene2D): DrawContext2D {
	s.paint(200.0, 200.0, 1.0);
	s.refreshScopes();
	resolveScopes();
	frameEnd();
	s.clearChanges();
	return s.view.context;
}

// The depth each screen draw stands at, FLAT for one with none and WRONG where the pipeline differs.
function depths(c: DrawContext2D): float32[] {
	const out: float32[] = [];
	for (let k: int32 = 0; k < c.commandTotal; k++) {
		const base: int32 = k * COMMAND_FLOATS;
		if ((c.commands[base + CMD_KIND] as int32) != (CommandKind.Draw as int32)) { continue; }
		const scope: int32 = (c.commands[base + CMD_SCOPE] as int32) * SCOPE_FLOATS;
		const deep: boolean = c.scopeValues[scope + SCOPE_DEEP] != 0.0;
		const agrees: boolean = deep == (commandTarget(c.commands, base) == DEEP_SCREEN);
		out.push(!agrees ? WRONG : deep ? c.scopeValues[scope + SCOPE_DEPTH] : FLAT);
	}
	return out;
}

function same(found: float32[], expected: float32[]): boolean {
	if (found.length != expected.length) { return false; }
	for (let i: int32 = 0; i < (expected.length as int32); i++) {
		if (found[i] != expected[i]) { return false; }
	}
	return true;
}

function box(s: Scene2D, x: float32): NodeRef { return s.rect(20.0, 20.0, INK).at(x, 10.0); }

function black(): Scene2D { return Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0)); }

test "a depth holds for the node and its subtree, and one of its own for a node below" {
	const s = black();
	s.add(box(s, 0.0));
	const name = s.add(box(s, 30.0).setDepth(0.75));
	name.addChild(box(s, 5.0));
	name.addChild(box(s, 10.0).setDepth(0.25));
	s.add(box(s, 60.0));
	assert same(depths(frame(s)), [FLAT, 0.75, 0.25, FLAT]);
}

test "a depth that moves is written to its scope alone, and one taken away joins the run again" {
	const s = black();
	s.add(box(s, 0.0));
	const name = s.add(box(s, 30.0).setDepth(0.75));
	frame(s);
	const patches: int32 = s.patches;
	name.setDepth(0.5);
	assert same(depths(frame(s)), [FLAT, 0.5]);
	assert s.patches == patches + 1 && s.repainted == 0;
	name.clearDepth();
	assert same(depths(frame(s)), [FLAT]);
	name.setDepth(0.25);
	assert same(depths(frame(s)), [FLAT, 0.25]);
}

test "a depth outside the buffer shows nothing of the node, and NaN neither" {
	const s = black();
	const name = s.add(box(s, 30.0).setDepth(1.5));
	const outside: float32[] = [1.5, -0.25, Number.NaN as float32];
	for (const depth of outside) {
		name.setDepth(depth);
		const c = frame(s);
		const scope: int32 = (c.commands[CMD_SCOPE] as int32) * SCOPE_FLOATS;
		assert c.scopeValues[scope + SCOPE_DEEP] == 1.0 && c.scopeValues[scope + SCOPE_DEPTH] == 0.0;
		assert c.scopeValues[scope + 4] == 0.0 && c.scopeValues[scope + 5] == 0.0;
	}
	name.setDepth(1.0);
	const shown = frame(s);
	const at: int32 = (shown.commands[CMD_SCOPE] as int32) * SCOPE_FLOATS;
	assert shown.scopeValues[at + 4] == 200.0 && shown.scopeValues[at + 5] == 200.0;
}

test "a scroll inside a depth keeps the depth and its own clip" {
	const s = black();
	const card = s.add(s.group().setDepth(0.5));
	const list = s.mask(40.0, 40.0).at(10.0, 10.0);
	card.addChild(list);
	list.addChild(box(s, 0.0));
	list.scrollTo(0.0, 5.0);
	const c = frame(s);
	assert same(depths(c), [0.5]);
	const scope: int32 = (c.commands[CMD_SCOPE] as int32) * SCOPE_FLOATS;
	assert c.scopeValues[scope + 1] == -5.0;
	assert c.scopeValues[scope + 2] == 10.0 && c.scopeValues[scope + 4] == 40.0;
}

test "nodes at depths under a parent that promises no overlap keep their own" {
	const s = black();
	const list = s.add(s.group().setNoOverlap(true));
	for (let k: int32 = 0; k < 3; k++) {
		const row = s.group().setDepth(0.25 * ((k + 1) as float32));
		row.addChild(box(s, 30.0 * (k as float32)));
		list.addChild(row);
	}
	assert same(depths(frame(s)), [0.25, 0.5, 0.75]);
}

test "a box at a depth that hides the frame is no clear colour" {
	const s = black();
	const cover = s.add(s.rect(200.0, 200.0, INK));
	const size: FrameSize = { width: 200, height: 200, dpi: 1.0 };
	const fill = (): int32 => {
		const c = frame(s);
		return openingFill(
			c.commands, c.commandTotal, c.scopeValues, c.scopeTotal, c.uiInstances, size, s.clear).instances;
	};
	assert fill() == 1;
	cover.setDepth(0.5);
	assert fill() == 0;
}

when (voidDummy) {
	import { doorSetup, doorShutdown } from "../gpu/doorGpu";
	import { setup2d } from "../void2d/draw";
	import { close } from "../void2d/scene";

	test "a filtered node's picture takes the depth and what is drawn into its target does not" {
		doorSetup(null, null, 2, 0, 1);
		setup2d();
		const s = black();
		const card = s.add(box(s, 30.0).setDepth(0.5));
		card.setFilter(blurFilter(2.0));
		const c = frame(s);
		assert same(depths(c), [0.5]);
		assert c.targetCommandTotal > 0;
		for (let k: int32 = 0; k < c.targetCommandTotal; k++) {
			const base: int32 = k * COMMAND_FLOATS;
			if ((c.targetCommands[base + CMD_KIND] as int32) != (CommandKind.Draw as int32)) { continue; }
			assert commandTarget(c.targetCommands, base) == 1;
		}
		s.close();
		doorShutdown();
	}
}
