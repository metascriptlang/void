import { Vec4f, vec4f } from "../shader/std";
import { PixelColor } from "../void2d/shader2d";
import { shader2d } from "../void2d/appShader";
import {
	NO_BLOCK_SLOT, shaderBlockFloats, shaderBlockSlot, shaderName, shaderProgramBase, programBase,
} from "../void2d/programs.ms";
import {
	Program2D, PROGRAMS_2D, PIPELINE_SLOTS, commandField, commandCount, drawCommandCount,
	breakReasonName, shaderBlockCount, shaderBlockField, shaderPipelineSlot, pipelineWanted,
	CMD_SHADER, CMD_SHADER_BLOCK, CMD_BREAK, CMD_VERTEX_COUNT, COMMAND_FLOATS, NO_SHADER,
	CMD_KIND, CMD_EFFECT, CommandKind, EFFECT_FLOATS, NO_EFFECT, effectField,
	useDefaultContext,
} from "../void2d/displayList";
import {
	begin2d, clearShader, drawRect, finishRecording, frameEnd, setSceneSmooth, setShader,
} from "../void2d/draw";
import { NodeRef, Scene2D, setColorAdd, shaderFilter } from "../void2d/node";
import { add, paint } from "../void2d/scene";
import { sync, draw } from "../void2d/render";
import { Color, Filter, FilterKind, identity2d, rgba, vec2 } from "../void2d/types";
import { BlendMode } from "../gpu/state";
import { uniformSize, writeUniform } from "../shader/uniform";
import { zeroFloats } from "../void2d/zeros";
import { colorMatrixGrayscale } from "../void2d/effect";

export struct AppTint {
	tint: Vec4f;
	amount: float32;
}

struct AppTintBindings {
	appTint: AppTint;
}

function appTinted(pixel: PixelColor, b: AppTintBindings): PixelColor {
	const target: Vec4f = b.appTint.tint * pixel.color.w;
	return {
		color: pixel.color + (target - pixel.color) * b.appTint.amount,
		uv: pixel.uv,
	};
}

function inverted(pixel: PixelColor): PixelColor {
	const c: Vec4f = pixel.color;
	return { color: vec4f(c.w - c.x, c.w - c.y, c.w - c.z, c.w), uv: pixel.uv };
}

shader2d(appTint, appTinted);
shader2d(appInvert, inverted);

test "an app shader registers past void2d's programs with its block slot per program" {
	assert appTint.index == 1 && appInvert.index == 2;
	assert shaderName(appTint.index) == "appTint";
	assert shaderProgramBase(0) == programBase;
	assert shaderProgramBase(appTint.index) >= programBase + PROGRAMS_2D;
	assert shaderProgramBase(appInvert.index) == shaderProgramBase(appTint.index) + PROGRAMS_2D;
	assert shaderBlockFloats(appTint.index) == 8;
	assert shaderBlockFloats(appInvert.index) == 0;
	assert shaderBlockSlot(appTint.index, Program2D.Sprite as int32) == 1;
	assert shaderBlockSlot(appTint.index, Program2D.Ui as int32) == 2;
	assert shaderBlockSlot(appTint.index, Program2D.Vertex as int32) == 2;
	assert shaderBlockSlot(appTint.index, Program2D.Blur as int32) == NO_BLOCK_SLOT;
	assert shaderBlockSlot(appInvert.index, Program2D.Sprite as int32) == NO_BLOCK_SLOT;
	assert shaderBlockSlot(0, Program2D.Sprite as int32) == NO_BLOCK_SLOT;
}

const WHITE: Color = rgba(1.0, 1.0, 1.0, 1.0);

function tintBlock(r: float32, amount: float32): float32[] {
	const params: AppTint = { tint: vec4f(r, 0.0, 0.0, 1.0), amount: amount };
	const block: float32[] = zeroFloats(uniformSize<AppTint>() / 4);
	writeUniform<AppTint>(block, 0, params);
	return block;
}

function box(x: float32): void {
	drawRect(vec2(x, 0.0), vec2(8.0, 8.0), WHITE, BlendMode.Alpha);
}

function shaderOf(command: int32): int32 { return commandField(command, CMD_SHADER) as int32; }
function blockOf(command: int32): int32 {
	return commandField(command, CMD_SHADER_BLOCK) as int32;
}
function reasonOf(command: int32): string {
	return breakReasonName(commandField(command, CMD_BREAK) as int32);
}

function recordedFloats(): float32[] {
	const out: float32[] = [];
	for (let i: int32 = 0; i < commandCount(); i++) {
		for (let f: int32 = 0; f < COMMAND_FLOATS; f++) { out.push(commandField(i, f)); }
	}
	return out;
}

test "a draw carries its app shader and block row, and a change of either breaks the batch" {
	begin2d(200.0, 100.0, 1.0);
	box(0.0);
	setShader(appTint.index, tintBlock(1.0, 0.5));
	box(10.0);
	box(20.0);
	setShader(appTint.index, tintBlock(1.0, 0.5));
	box(30.0);
	setShader(appTint.index, tintBlock(0.0, 0.5));
	box(40.0);
	setShader(appInvert.index, []);
	box(50.0);
	clearShader();
	box(60.0);
	finishRecording();
	assert drawCommandCount() == 5;
	assert shaderOf(0) == NO_SHADER && blockOf(0) == 0;
	assert shaderOf(1) == appTint.index && blockOf(1) == 0 && reasonOf(1) == "shader";
	assert (commandField(1, CMD_VERTEX_COUNT) as int32) == 18;
	assert shaderOf(2) == appTint.index && blockOf(2) == 1 && reasonOf(2) == "shader";
	assert shaderOf(3) == appInvert.index && blockOf(3) == 0 && reasonOf(3) == "shader";
	assert shaderOf(4) == NO_SHADER && blockOf(4) == 0 && reasonOf(4) == "shader";
	assert shaderBlockCount() == 2;
}

test "a block is copied into the context's table when it is recorded" {
	begin2d(200.0, 100.0, 1.0);
	const block: float32[] = tintBlock(0.25, 0.75);
	setShader(appTint.index, block);
	box(0.0);
	block[0] = 9.0;
	finishRecording();
	assert shaderBlockField(0, 0) == 0.25;
	assert shaderBlockField(0, 4) == 0.75;
	assert shaderBlockField(0, uniformSize<AppTint>() / 4) == 0.0;
}

test "a scene with no app shader records the stream it recorded before shaders existed" {
	begin2d(200.0, 100.0, 1.0);
	box(0.0);
	box(10.0);
	finishRecording();
	const plain: float32[] = recordedFloats();
	begin2d(200.0, 100.0, 1.0);
	clearShader();
	box(0.0);
	setShader(NO_SHADER, []);
	box(10.0);
	finishRecording();
	const cleared: float32[] = recordedFloats();
	assert plain.length == cleared.length && shaderBlockCount() == 0;
	for (let k: int32 = 0; k < (plain.length as int32); k++) { assert plain[k] == cleared[k]; }
	assert shaderOf(0) == NO_SHADER && blockOf(0) == 0;
}

test "a shaded draw wants its shader's pipeline and not void2d's own" {
	begin2d(200.0, 100.0, 1.0);
	setShader(appTint.index, tintBlock(1.0, 1.0));
	box(0.0);
	finishRecording();
	const slot: int32 = shaderPipelineSlot(appTint.index, Program2D.VertexPlain as int32, 0,
		BlendMode.Alpha as int32);
	assert slot >= PIPELINE_SLOTS && pipelineWanted(slot);
}

test "a node's shader reaches the draws of its own content" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	s.add(s.rect(10.0, 10.0, WHITE).at(0.0, 0.0));
	const shaded = s.add(s.rect(10.0, 10.0, WHITE).at(20.0, 0.0));
	shaded.setShader(appTint, tintBlock(0.5, 1.0));
	s.add(s.rect(10.0, 10.0, WHITE).at(40.0, 0.0));
	const root = s.refOf(s.root);
	setSceneSmooth(true);
	begin2d(100.0, 20.0, 1.0);
	root.sync(identity2d(), true);
	root.draw(1.0, 100.0, 20.0);
	finishRecording();
	assert drawCommandCount() == 3;
	assert shaderOf(0) == NO_SHADER;
	assert shaderOf(1) == appTint.index && reasonOf(1) == "shader";
	assert shaderBlockField(blockOf(1), 0) == 0.5;
	assert shaderOf(2) == NO_SHADER && reasonOf(2) == "shader";
	frameEnd();
}

test "a Shader filter step names its shader and keeps a copy of its block" {
	const block: float32[] = tintBlock(0.0, 1.0);
	const f: Filter = shaderFilter(appTint, block);
	block[3] = 9.0;
	assert f.kind === FilterKind.Shader && f.shader == appTint.index;
	assert (f.shaderBlock.length as int32) == shaderBlockFloats(appTint.index);
	assert f.shaderBlock[3] == 1.0;
}

struct Frame {
	floats: float32[];
	draws: int32;
}

// Every command with the block and effect floats its row holds in place of the row's index, so
// a frame patched in place and a frame recorded whole compare by what each draw reads. The
// default context is current again after it, as begin2d leaves it.
function readFrame(s: Scene2D): Frame {
	s.paint(100.0, 20.0, 1.0);
	const out: float32[] = [];
	for (let i: int32 = 0; i < commandCount(); i++) {
		for (let f: int32 = 0; f < COMMAND_FLOATS; f++) {
			if (f != CMD_SHADER_BLOCK && f != CMD_EFFECT) { out.push(commandField(i, f)); }
		}
		if ((commandField(i, CMD_KIND) as int32) != (CommandKind.Draw as int32)) { continue; }
		for (let k: int32 = 0; k < shaderBlockFloats(shaderOf(i)); k++) {
			out.push(shaderBlockField(blockOf(i), k));
		}
		const effect: int32 = commandField(i, CMD_EFFECT) as int32;
		if (effect == NO_EFFECT) { continue; }
		for (let k: int32 = 0; k < EFFECT_FLOATS; k++) { out.push(effectField(effect, k)); }
	}
	const draws: int32 = drawCommandCount();
	frameEnd();
	s.clearChanges();
	useDefaultContext();
	return { floats: out, draws: draws };
}

function recordedWhole(s: Scene2D): Frame {
	s.view.context.painted = false;
	return readFrame(s);
}

function sameFloats(a: Frame, b: Frame): boolean {
	if (a.floats.length != b.floats.length) { return false; }
	for (let k: int32 = 0; k < (a.floats.length as int32); k++) {
		if (a.floats[k] != b.floats[k]) { return false; }
	}
	return true;
}

function twoBoxes(s: Scene2D): [NodeRef, NodeRef] {
	const first = s.add(s.rect(10.0, 10.0, WHITE).at(0.0, 0.0));
	const second = s.add(s.rect(10.0, 10.0, WHITE).at(20.0, 0.0));
	return [first, second];
}

test "a node repainted in place leaves the block of a later node that kept its row" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const [first, second] = twoBoxes(s);
	first.setShader(appTint, tintBlock(1.0, 0.5));
	second.setShader(appTint, tintBlock(1.0, 0.5));
	assert readFrame(s).draws == 1;
	first.setShader(appTint, tintBlock(0.0, 0.5));
	const patched: Frame = readFrame(s);
	const whole: Frame = recordedWhole(s);
	assert sameFloats(patched, whole) && whole.draws == 2;
}

test "a node repainted in place leaves the effect of a later node that kept its row" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const [first, second] = twoBoxes(s);
	first.setColorAdd(rgba(0.25, 0.0, 0.0, 0.0));
	second.setColorAdd(rgba(0.25, 0.0, 0.0, 0.0));
	assert readFrame(s).draws == 1;
	first.setColorAdd(rgba(0.0, 0.5, 0.0, 0.0));
	const patched: Frame = readFrame(s);
	const whole: Frame = recordedWhole(s);
	assert sameFloats(patched, whole) && whole.draws == 2;
}

test "a node repainted in place leaves the colour matrix of a later node that kept its row" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const [first, second] = twoBoxes(s);
	first.setColorMatrix(colorMatrixGrayscale(1.0));
	second.setColorMatrix(colorMatrixGrayscale(1.0));
	assert readFrame(s).draws == 1;
	first.setColorMatrix(colorMatrixGrayscale(0.5));
	const patched: Frame = readFrame(s);
	const whole: Frame = recordedWhole(s);
	assert sameFloats(patched, whole) && whole.draws == 2;
}

test "a node whose block row no later node reads still takes a new block in place" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const [first, second] = twoBoxes(s);
	first.setShader(appTint, tintBlock(1.0, 0.5));
	second.setShader(appTint, tintBlock(0.5, 0.5));
	readFrame(s);
	const patches: int32 = s.patches;
	first.setShader(appTint, tintBlock(0.0, 0.5));
	const patched: Frame = readFrame(s);
	assert s.patches == patches + 1;
	assert sameFloats(patched, recordedWhole(s));
}

test "a node sharing its rows is still repainted in place when they keep their floats" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const [first, second] = twoBoxes(s);
	first.setShader(appTint, tintBlock(1.0, 0.5)).setColorAdd(rgba(0.25, 0.0, 0.0, 0.0));
	second.setShader(appTint, tintBlock(1.0, 0.5)).setColorAdd(rgba(0.25, 0.0, 0.0, 0.0));
	readFrame(s);
	const patches: int32 = s.patches;
	first.setColor(rgba(0.5, 0.5, 0.5, 1.0));
	const patched: Frame = readFrame(s);
	assert s.patches == patches + 1;
	assert sameFloats(patched, recordedWhole(s)) && patched.draws == 1;
}
