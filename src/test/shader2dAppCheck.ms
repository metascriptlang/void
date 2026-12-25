import { Sampler, Texture2d, Vec4f, vec4f, textureSample } from "../shader/std";
import { PixelColor } from "../void2d/shader2d";
import { shader2d } from "../void2d/appShader";
import {
	NO_BLOCK_SLOT, shaderBlockFloats, shaderBlockSlot, shaderName, shaderProgramBase, programBase,
	shaderTextureCount, shaderViewSlot, shaderSamplerSlot, texturesRefusal, blockRefusal,
} from "../void2d/programs.ms";
import {
	Program2D, PROGRAMS_2D, PIPELINE_SLOTS, commandField, commandCount, drawCommandCount,
	breakReasonName, shaderBlockCount, shaderBlockField, shaderPipelineSlot, pipelineWanted,
	CMD_SHADER, CMD_SHADER_BLOCK, CMD_BREAK, CMD_VERTEX_COUNT, COMMAND_FLOATS, NO_SHADER,
	CMD_INSTANCE_COUNT, CMD_KIND, CMD_EFFECT, CommandKind, EFFECT_FLOATS, NO_EFFECT, effectField,
	useDefaultContext, AppTexture, shaderRowView, shaderRowSampler,
	SHADER_BLOCK_FLOATS, spriteInstanceCount, spriteInstanceField,
} from "../void2d/displayList";
import { writeAppTextures, void2dSetup, void2dWhiteView } from "../void2d/batcher";
import { doorSetup, doorShutdown } from "../gpu/doorGpu.ms";
import { DOOR_BINDING_LENGTH, DOOR_BINDING_SAMPLER, DOOR_BINDING_VIEW } from "../gpu/doorWords.ms";
import {
	begin2d, clearShader, drawRect, finishRecording, frameEnd, setSceneSmooth, setShader,
} from "../void2d/draw";
import { NodeRef, Scene2D, setColorAdd, shaderFilter, shaderTexturesAt } from "../void2d/node";
import { add, paint } from "../void2d/scene";
import { sync, draw } from "../void2d/render";
import {
	Color, Filter, TextureSource, WHITE_SOURCE, FilterKind, identity2d, rgba, vec2, whiteTile,
} from "../void2d/types";
import { REC_SPRITE_FLOATS } from "../void2d/instanceLayout";
import { BlendMode } from "../gpu/state";
import { Texture } from "../gpu/texture";
import { uniformSize, writeUniform } from "../shader/uniform";
import { zeroFloats, zeroWords } from "../void2d/zeros";
import { colorMatrixGrayscale } from "../void2d/effect";
import { ImageId, ImageViewId, NO_VIEW } from "../gpu/handles";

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

struct AppMaskBindings {
	appTint: AppTint;
	maskTex: Texture2d;
	maskSmp: Sampler;
	noiseTex: Texture2d;
	noiseSmp: Sampler;
}

function appMasked(pixel: PixelColor, b: AppMaskBindings): PixelColor {
	const mask: Vec4f = textureSample(b.maskTex, b.maskSmp, pixel.uv);
	const noise: Vec4f = textureSample(b.noiseTex, b.noiseSmp, pixel.uv);
	return { color: pixel.color * mask.w + noise * b.appTint.amount, uv: pixel.uv };
}

shader2d(appTint, appTinted);
shader2d(appMask, appMasked);
shader2d(appInvert, inverted);

test "an app shader registers past void2d's programs with its block slot per program" {
	assert appTint.index == 1 && appMask.index == 2 && appInvert.index == 3;
	assert shaderName(appTint.index) == "appTint";
	assert shaderProgramBase(0) == programBase;
	assert shaderProgramBase(appTint.index) >= programBase + PROGRAMS_2D;
	assert shaderProgramBase(appInvert.index) == shaderProgramBase(appMask.index) + PROGRAMS_2D;
	assert shaderBlockFloats(appTint.index) == 8;
	assert shaderBlockFloats(appInvert.index) == 0;
	assert shaderBlockSlot(appTint.index, Program2D.Sprite as int32) == 1;
	assert shaderBlockSlot(appTint.index, Program2D.Ui as int32) == 2;
	assert shaderBlockSlot(appTint.index, Program2D.Vertex as int32) == 2;
	assert shaderBlockSlot(appTint.index, Program2D.Blur as int32) == NO_BLOCK_SLOT;
	assert shaderBlockSlot(appInvert.index, Program2D.Sprite as int32) == NO_BLOCK_SLOT;
	assert shaderBlockSlot(0, Program2D.Sprite as int32) == NO_BLOCK_SLOT;
}

test "an app shader's views and samplers are read back per program, and two textures drop spriteMulti" {
	assert shaderTextureCount(appTint.index) == 0 && shaderTextureCount(0) == 0;
	assert shaderTextureCount(appMask.index) == 2;
	assert shaderBlockFloats(appMask.index) == 8;
	const sprite: int32 = Program2D.Sprite as int32;
	const ui: int32 = Program2D.Ui as int32;
	assert shaderViewSlot(appMask.index, sprite, 0) == 1 && shaderViewSlot(appMask.index, sprite, 1) == 2;
	assert shaderSamplerSlot(appMask.index, sprite, 0) == 33 && shaderSamplerSlot(appMask.index, sprite, 1) == 34;
	assert shaderSamplerSlot(appMask.index, ui, 0) == 33 && shaderSamplerSlot(appMask.index, ui, 1) == 34;
	assert shaderViewSlot(appMask.index, ui, 0) != NO_BLOCK_SLOT;
	assert shaderViewSlot(appMask.index, sprite, 2) == NO_BLOCK_SLOT;
	assert shaderViewSlot(appMask.index, Program2D.SpriteMulti as int32, 0) == NO_BLOCK_SLOT;
	assert shaderViewSlot(appTint.index, sprite, 0) == NO_BLOCK_SLOT;
}

test "registration refuses by name what a block row cannot carry" {
	assert texturesRefusal(1, 2, 2, 2) == "" && texturesRefusal(1, 4, 4, -1) == "";
	assert texturesRefusal(1, 5, 5, -1).includes("past the 4");
	assert texturesRefusal(1, 2, 1, -1).includes("texture with no sampler");
	assert texturesRefusal(1, 1, 2, -1).includes("sampler with no texture");
	assert texturesRefusal(4, 1, 1, 2).includes("another program 2");
	assert blockRefusal(52, 4) == "" && blockRefusal(58, 2) == "";
	assert blockRefusal(53, 4).includes("past the 52");
	assert blockRefusal(59, 2).includes("past the 58");
	assert blockRefusal(64, 0) == "" && blockRefusal(65, 0) != "";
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

// Rows of a shaded box and a plain one, listed so that every row's first draw comes before any second.
function shadedRows(reds: Readonly<Span<float32>>): string {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const list = s.add(s.group());
	for (let k: int32 = 0; k < (reds.length as int32); k++) {
		const row = s.rect(10.0, 10.0, WHITE).at(0.0, (k as float32) * 12.0);
		list.addChild(row.setShader(appTint, tintBlock(reds[k], 1.0)));
		row.addChild(s.rect(4.0, 4.0, WHITE).at(20.0, 0.0));
	}
	list.setNoOverlap(true);
	s.paint(200.0, 100.0, 1.0);
	let out: string = "";
	for (let c: int32 = 0; c < commandCount(); c++) {
		const count: int32 = commandField(c, CMD_INSTANCE_COUNT) as int32;
		out += shaderOf(c) == NO_SHADER ? `${count} plain, `
			: `${count} red ${shaderBlockField(blockOf(c), 0)} ${reasonOf(c)}, `;
	}
	frameEnd();
	return out;
}

test "rows promised not to overlap keep their own shader parameters and join equal ones" {
	assert shadedRows([0.25, 0.75, 0.25]) ==
		"1 red 0.25 shader, 1 red 0.75 shader, 1 red 0.25 shader, 3 plain, ";
	assert shadedRows([0.5, 0.5, 0.5]) == "3 red 0.5 shader, 3 plain, ";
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

test "a node of alpha 0 keeps its draw when an app shader decides its colour" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	s.add(s.rect(20.0, 20.0, rgba(1.0, 0.0, 0.0, 1.0)).setAlpha(0.0));
	s.paint(200.0, 100.0, 1.0);
	assert commandCount() == 0;
	frameEnd();
	s.add(s.rect(20.0, 20.0, rgba(1.0, 0.0, 0.0, 1.0)).setAlpha(0.0).setShader(appInvert, []));
	s.paint(200.0, 100.0, 1.0);
	assert commandCount() == 1 && shaderOf(0) == appInvert.index;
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

// Every sprite, and every command with the block and effect floats its row holds in place of the
// row's index, so a frame patched in place and a frame recorded whole compare by what each draw
// reads. The default context is current again after it, as begin2d leaves it.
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
		const count: int32 = shaderTextureCount(shaderOf(i));
		for (let t: int32 = 0; t < count; t++) {
			out.push(shaderRowView(blockOf(i), count, t) as float32);
			out.push(shaderRowSampler(blockOf(i), count, t) as float32);
		}
		const effect: int32 = commandField(i, CMD_EFFECT) as int32;
		if (effect == NO_EFFECT) { continue; }
		for (let k: int32 = 0; k < EFFECT_FLOATS; k++) { out.push(effectField(effect, k)); }
	}
	for (let i: int32 = 0; i < spriteInstanceCount(); i++) {
		for (let f: int32 = 0; f < REC_SPRITE_FLOATS; f++) {
			out.push(spriteInstanceField(i, f) as float32);
		}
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

test "sprites under app shaders that only moved are rewritten in place" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const birds: NodeRef[] = [];
	for (let k: int32 = 0; k < 6; k++) {
		birds.push(s.add(s.sprite(whiteTile(8.0, 8.0)).at(k as float32 * 9.0, 1.0)));
	}
	birds[0].setShader(appTint, tintBlock(1.0, 0.5));
	birds[1].setShader(appTint, tintBlock(1.0, 0.5));
	birds[2].setShader(appTint, tintBlock(0.5, 0.5));
	birds[3].setShader(appInvert, []);
	birds[4].setShader(appInvert, []).setColorAdd(rgba(0.25, 0.0, 0.0, 0.0));
	readFrame(s);
	for (let k: int32 = 0; k < 6; k++) { birds[k].setPosition(k as float32 * 9.0 + 1.5, 4.5); }
	const moved: Frame = readFrame(s);
	assert s.retiled == 5 && s.repainted == 1;
	assert sameFloats(moved, recordedWhole(s));
	birds[1].setPosition(2.0, 3.0).setShader(appTint, tintBlock(0.0, 0.5));
	assert sameFloats(readFrame(s), recordedWhole(s));
}

function maskTextures(low: uint32, high: uint32, sampler: int32): AppTexture[] {
	return [
		{ view: low as ImageViewId, sampler: sampler },
		{ view: 0x00ABCDEF as ImageViewId, sampler: 3 },
	];
}

test "a row with textures carries each view in 16-bit halves and its sampler after the block" {
	begin2d(200.0, 100.0, 1.0);
	setShader(appMask.index, tintBlock(0.25, 0.5), maskTextures(0x00123456, 0, 1));
	box(0.0);
	finishRecording();
	const row: int32 = blockOf(0);
	assert SHADER_BLOCK_FLOATS == 64 && shaderBlockField(row, 4) == 0.5;
	assert shaderBlockField(row, 58) == 0x3456 as float32 && shaderBlockField(row, 59) == 0x12 as float32;
	assert shaderBlockField(row, 61) == 0xCDEF as float32 && shaderBlockField(row, 62) == 0xAB as float32;
	assert shaderRowView(row, 2, 0) == (0x00123456 as uint32) && shaderRowSampler(row, 2, 0) == 1;
	assert shaderRowView(row, 2, 1) == (0x00ABCDEF as uint32) && shaderRowSampler(row, 2, 1) == 3;
}

test "a texture change is a new row that breaks the run, and equal textures share the row" {
	begin2d(200.0, 100.0, 1.0);
	setShader(appMask.index, tintBlock(0.25, 0.5), maskTextures(7, 0, 1));
	box(0.0);
	setShader(appMask.index, tintBlock(0.25, 0.5), maskTextures(7, 0, 1));
	box(10.0);
	setShader(appMask.index, tintBlock(0.25, 0.5), maskTextures(8, 0, 1));
	box(20.0);
	setShader(appMask.index, tintBlock(0.25, 0.5), maskTextures(8, 0, 2));
	box(30.0);
	finishRecording();
	assert drawCommandCount() == 3;
	assert blockOf(0) == 0 && blockOf(1) == 1 && blockOf(2) == 2;
	assert reasonOf(1) == "shader" && reasonOf(2) == "shader";
	assert shaderBlockCount() == 3;
}

function drawCommandOf(shader: int32): float32[] {
	const cmd: float32[] = [];
	for (let i: int32 = 0; i < commandCount(); i++) {
		if (shaderOf(i) != shader) { continue; }
		for (let f: int32 = 0; f < COMMAND_FLOATS; f++) { cmd.push(commandField(i, f)); }
		break;
	}
	return cmd;
}

function wholeBlocks(): float32[] {
	const out: float32[] = [];
	for (let r: int32 = 0; r < shaderBlockCount(); r++) {
		for (let k: int32 = 0; k < SHADER_BLOCK_FLOATS; k++) { out.push(shaderBlockField(r, k)); }
	}
	return out;
}

when (voidDummy) {
	test "a replay binds each app view and sampler at its program's slots, a view 0 as the white texel" {
		begin2d(200.0, 100.0, 1.0);
		setShader(appMask.index, tintBlock(0.25, 0.5), maskTextures(0, 0, 1));
		box(0.0);
		finishRecording();
		const cmd: float32[] = drawCommandOf(appMask.index);
		const blocks: float32[] = wholeBlocks();
		frameEnd();
		useDefaultContext();
		doorSetup(null, null, 2, 0, 1);
		void2dSetup();
		const words: uint32[] = zeroWords(DOOR_BINDING_LENGTH);
		const program: int32 = Program2D.Sprite as int32;
		assert shaderViewSlot(appMask.index, program, 0) == 1 && shaderViewSlot(appMask.index, program, 1) == 2;
		writeAppTextures(words, cmd, program, blocks);
		assert words[DOOR_BINDING_VIEW + 1] == void2dWhiteView() && void2dWhiteView() != NO_VIEW;
		assert words[DOOR_BINDING_VIEW + 2] == 0x00ABCDEF;
		assert words[DOOR_BINDING_SAMPLER + 1] != 0 && words[DOOR_BINDING_SAMPLER + 2] != 0;
		assert words[DOOR_BINDING_SAMPLER + 1] != words[DOOR_BINDING_SAMPLER + 2];
		assert words[DOOR_BINDING_VIEW] == 0 && words[DOOR_BINDING_SAMPLER] == 0;
		doorShutdown();
	}
}

test "a node keeps its textures in the row tail, and a repaint with the same ones changes nothing" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const [first] = twoBoxes(s);
	const i: int32 = first.id.index;
	first.setShader(appMask, tintBlock(1.0, 0.5), [WHITE_SOURCE, WHITE_SOURCE], [1, 3]);
	const held: AppTexture[] = s.shaderTexturesAt(i);
	assert held.length == 2 && held[0].view == NO_VIEW && held[0].sampler == 1 &&
		held[1].sampler == 3;
	s.clearChanges();
	first.setShader(appMask, tintBlock(1.0, 0.5), [WHITE_SOURCE, WHITE_SOURCE], [1, 3]);
	assert s.changed[i].isEmpty();
	first.setShader(appMask, tintBlock(1.0, 0.5), [WHITE_SOURCE, WHITE_SOURCE], [1, 2]);
	assert !s.changed[i].isEmpty() && s.shaderTexturesAt(i)[1].sampler == 2;
	first.setShader(appMask, tintBlock(1.0, 0.5), [WHITE_SOURCE, WHITE_SOURCE]);
	assert s.shaderTexturesAt(i)[0].sampler == 2 && s.shaderTexturesAt(i)[1].sampler == 2;
}

function appSource(view: uint32): TextureSource {
	return {
		texture: Texture.adopt(view as ImageId, view as ImageViewId, 4, 4),
		target: null,
		madeView: NO_VIEW,
	};
}

test "a node repainted with other textures leaves the textures of a later node that kept its row" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const [first, second] = twoBoxes(s);
	const mask: TextureSource = appSource(11);
	const noise: TextureSource = appSource(12);
	first.setShader(appMask, tintBlock(1.0, 0.5), [mask, noise]);
	second.setShader(appMask, tintBlock(1.0, 0.5), [mask, noise]);
	assert readFrame(s).draws == 1;
	first.setShader(appMask, tintBlock(1.0, 0.5), [noise, mask]);
	const patched: Frame = readFrame(s);
	const whole: Frame = recordedWhole(s);
	assert sameFloats(patched, whole) && whole.draws == 2;
}

test "a node repainted with the same textures is patched in place" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const [first, second] = twoBoxes(s);
	const mask: TextureSource = appSource(11);
	const noise: TextureSource = appSource(12);
	first.setShader(appMask, tintBlock(1.0, 0.5), [mask, noise]);
	second.setShader(appMask, tintBlock(1.0, 0.5), [mask, noise]);
	readFrame(s);
	const patches: int32 = s.patches;
	first.setShader(appMask, tintBlock(1.0, 0.5), [mask, noise]);
	first.setColor(rgba(0.5, 0.5, 0.5, 1.0));
	const patched: Frame = readFrame(s);
	assert s.patches == patches + 1;
	assert sameFloats(patched, recordedWhole(s)) && patched.draws == 1;
}

test "a Shader filter step keeps its app textures and the param that takes its input" {
	const f: Filter = shaderFilter(appMask, tintBlock(0.0, 1.0), [appSource(11)], 1, [3]);
	assert f.shaderInput == 1 && f.shaderViews.length == 2 && f.shaderSamplers.length == 2;
	assert f.shaderViews[0] == (11 as uint32) && f.shaderSamplers[0] == 3 &&
		f.shaderSamplers[1] == 2;
	const none: Filter = shaderFilter(appTint, tintBlock(0.0, 1.0));
	assert none.shaderInput == -1 && none.shaderViews.length == 0;
	const both: Filter = shaderFilter(appMask, tintBlock(0.0, 1.0), [], 1, [], 0);
	assert both.shaderInput == 1 && both.shaderSource == 0 && both.shaderViews.length == 2;
}
