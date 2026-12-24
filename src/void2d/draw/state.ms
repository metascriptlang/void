import {
	BreakReason, NO_SHADER, SOURCE_PREMULTIPLIED, samplerIndex, DrawContext2D, currentContext,
	pushShaderBlock, shaderBlockField, AppTexture, shaderRowView, shaderRowSampler, shareBlockRow,
} from "../displayList";
import { Smooth } from "../types";
import { Homography2D, identityHomography } from "../homography";
import { shaderBlockFloats, shaderName, shaderTextureCount } from "../programs.ms";
import { closeRun, openRun } from "./run";

function sameBlock(
	ctx: DrawContext2D, block: Readonly<Span<float32>>, textures: Readonly<Span<AppTexture>>,
): boolean {
	for (let i: int32 = 0; i < (block.length as int32); i++) {
		if (shaderBlockField(ctx.curBlock, i) != block[i]) { return false; }
	}
	const count: int32 = textures.length as int32;
	for (let t: int32 = 0; t < count; t++) {
		if (shaderRowView(ctx.curBlock, count, t) != textures[t].view ||
			shaderRowSampler(ctx.curBlock, count, t) != textures[t].sampler) { return false; }
	}
	return true;
}

// h2d breaks a batch on a new shader list and on a new parameter set (`RenderContext.hx:774-813`);
// the block is copied into the context's table as it is recorded, as setEffect copies its matrix.
export function setShader(
	shader: int32, block: Readonly<Span<float32>>, textures: Readonly<Span<AppTexture>> = [],
): void {
	const ctx: DrawContext2D = currentContext();
	const floats: int32 = shaderBlockFloats(shader);
	const count: int32 = shaderTextureCount(shader);
	if ((textures.length as int32) != count) {
		console.log(`void2d: shader '${shaderName(shader)}' takes ${count} textures, ` +
			`given ${textures.length}`);
		unreachable;
	}
	for (const t of textures) {
		if (t.sampler < 0 || t.sampler > 3) {
			console.log(`void2d: shader '${shaderName(shader)}' given sampler ${t.sampler}; ` +
				"a sampler index is 0 to 3");
			unreachable;
		}
	}
	const rowed: boolean = floats > 0 || count > 0;
	if ((block.length as int32) != floats) {
		console.log(`void2d: shader '${shaderName(shader)}' takes a block of ${floats} floats, ` +
			`given ${block.length}`);
		unreachable;
	}
	if (shader == ctx.curShader && (!rowed || sameBlock(ctx, block, textures))) {
		if (rowed) { shareBlockRow(ctx.curBlock); }
		return;
	}
	closeRun();
	ctx.curShader = shader;
	ctx.curBlock = rowed ? pushShaderBlock(block, textures) : 0;
	openRun(BreakReason.Shader);
}

export function clearShader(): void {
	const ctx: DrawContext2D = currentContext();
	if (ctx.curShader == NO_SHADER) { return; }
	closeRun();
	ctx.curShader = NO_SHADER;
	ctx.curBlock = 0;
	openRun(BreakReason.Shader);
}

// The scene's default for nodes whose `smooth` is `Smooth.Inherit`. Set once per bracket by
// `Scene.present`, before the walk; changing it mid-walk would make two nodes with identical
// state sample differently, which is exactly the bug a tri-state invites.
export function setSceneSmooth(s: boolean): void {
	const ctx: DrawContext2D = currentContext();
	ctx.sceneSmooth = s;
}

export function sceneSmoothDefault(): boolean {
	const ctx: DrawContext2D = currentContext();
	return ctx.sceneSmooth;
}

// h2d.Drawable.smooth and h2d.Drawable.tileWrap, resolved: linear vs nearest sampling, and
// repeat vs clamp at the tile's edge. Batch state — a change closes the run, because a
// sampler is bound per draw.
export function setSampler(smooth: Smooth, tileWrap: boolean): void {
	const ctx: DrawContext2D = currentContext();
	const on: boolean = smooth == Smooth.Inherit ? ctx.sceneSmooth : smooth == Smooth.On;
	const want: int32 = samplerIndex(on, tileWrap) +
		(ctx.curSampler >= SOURCE_PREMULTIPLIED ? SOURCE_PREMULTIPLIED : 0);
	if (want == ctx.curSampler) { return; }
	closeRun();
	ctx.curSampler = want;
	openRun(BreakReason.Sampler);
}

// The vertex quads that follow are points of a plane `m` maps into the pass, in the pass's own
// coordinates, as every other draw takes them; the target origin is folded into `m` here because
// pushVertex subtracts it before the shader applies `m`. `m` must be projective: an affine map
// is applied to the corners instead.
export function setHomography(m: Homography2D): void {
	if (m.g == 0.0 && m.h == 0.0) {
		console.log("void2d: setHomography takes a projective map; " +
			"apply an affine one to the corners");
		unreachable;
	}
	const ctx: DrawContext2D = currentContext();
	closeRun();
	const into: Homography2D = {
		a: 1.0, b: 0.0, c: 0.0, d: 1.0, tx: -ctx.originX, ty: -ctx.originY, g: 0.0, h: 0.0, i: 1.0,
	};
	const from: Homography2D = {
		a: 1.0, b: 0.0, c: 0.0, d: 1.0, tx: ctx.originX, ty: ctx.originY, g: 0.0, h: 0.0, i: 1.0,
	};
	ctx.curHomography = into * m * from;
	openRun(BreakReason.Projection);
}

export function projecting(): boolean {
	const h: Homography2D = currentContext().curHomography;
	return h.g != 0.0 || h.h != 0.0;
}

export function clearHomography(): void {
	const ctx: DrawContext2D = currentContext();
	closeRun();
	ctx.curHomography = identityHomography();
	openRun(BreakReason.Projection);
}
