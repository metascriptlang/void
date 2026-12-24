import { TextureSource } from "../types";
import {
	SHADER_BLOCK_FLOATS,
	NO_SHADER,
	AppTexture,
	readAppTexture,
	writeAppTexture,
} from "../displayList";
import { Shader2D, shaderBlockFloats, shaderName, shaderTextureCount } from "../programs.ms";
import { Changed, NO_SHADER_ROW } from "./records";
import { Scene2D } from "./store";
import { NodeRef, liveRow, markChanged } from "./nodeRef";

export const SMOOTH_CLAMP_SAMPLER: int32 = 2;

export function samplerAt(
	call: string, shader: Shader2D, samplers: Readonly<Span<int32>>, k: int32,
): int32 {
	const sampler: int32 = samplers.length > 0 ? samplers[k] : SMOOTH_CLAMP_SAMPLER;
	if (sampler < 0 || sampler > 3) {
		console.log(`void2d: ${call} '${shaderName(shader.index)}' given sampler ${sampler}; ` +
			"a sampler index is 0 to 3");
		unreachable;
	}
	return sampler;
}

function claimShaderRow(this s: Scene2D): int32 {
	const free: int32 = s.freeShaderRows.length as int32;
	if (free > 0) {
		const row: int32 = s.freeShaderRows[free - 1];
		s.freeShaderRows.pop();
		return row;
	}
	s.shaderUses.push(NO_SHADER);
	for (let k: int32 = 0; k < SHADER_BLOCK_FLOATS; k++) { s.shaderBlocks.push(0.0); }
	return (s.shaderUses.length as int32) - 1;
}

// h2d.Drawable.addShader with one shader per drawable: the node and what it draws go through
// the app's programs, with `block` written as its uniform block (writeUniform of the block type)
// and one texture per Sampler2D param, each with a sampler index 0 to 3 (smooth bit 2, wrap bit 1;
// none given is smooth and clamped). The views are read when this is called. `PixelColor.uv` is the
// texture's under an image or a glyph, 0 to 1 over any other box, and (0, 0) in a Graphics fill
// that has no gradient or picture.
export function setShader(
	this n: NodeRef, shader: Shader2D, block: Readonly<Span<float32>>,
	textures: TextureSource[] = [], samplers: Readonly<Span<int32>> = [],
): NodeRef {
	const i: int32 = n.liveRow("setShader");
	const s: Scene2D = n.scene;
	const floats: int32 = shaderBlockFloats(shader.index);
	const count: int32 = shaderTextureCount(shader.index);
	if ((block.length as int32) != floats || (textures.length as int32) != count ||
		(samplers.length > 0 && (samplers.length as int32) != count)) {
		console.log(`void2d: shader '${shaderName(shader.index)}' takes a block of ${floats} ` +
			`floats and ${count} textures with their samplers, given ${block.length} floats, ` +
			`${textures.length} textures, ${samplers.length} samplers`);
		unreachable;
	}
	const bound: AppTexture[] = [];
	for (let t: int32 = 0; t < count; t++) {
		const sampler: int32 = samplerAt("shader", shader, samplers, t);
		bound.push({ view: textures[t].view(), sampler: sampler });
	}
	let row: int32 = s.paints[i].shaderRow;
	if (row == NO_SHADER_ROW) {
		row = s.claimShaderRow();
		s.paints[i] = { ...s.paints[i], shaderRow: row };
	} else if (s.shaderUses[row] == shader.index) {
		let same: boolean = true;
		for (let k: int32 = 0; k < floats; k++) {
			if (s.shaderBlocks[row * SHADER_BLOCK_FLOATS + k] != block[k]) { same = false; }
		}
		for (let t: int32 = 0; t < count; t++) {
			const held: AppTexture = readAppTexture(s.shaderBlocks, row, count, t);
			if (held.view != bound[t].view || held.sampler != bound[t].sampler) { same = false; }
		}
		if (same) { return n; }
	}
	s.shaderUses[row] = shader.index;
	for (let k: int32 = 0; k < SHADER_BLOCK_FLOATS; k++) {
		s.shaderBlocks[row * SHADER_BLOCK_FLOATS + k] = k < floats ? block[k] : 0.0;
	}
	for (let t: int32 = 0; t < count; t++) {
		writeAppTexture(s.shaderBlocks, row, count, t, bound[t]);
	}
	s.markChanged(i, Changed.Paint);
	return n;
}

export function clearShader(this n: NodeRef): NodeRef {
	const i: int32 = n.liveRow("clearShader");
	const s: Scene2D = n.scene;
	const row: int32 = s.paints[i].shaderRow;
	if (row == NO_SHADER_ROW) { return n; }
	s.freeShaderRows.push(row);
	s.paints[i] = { ...s.paints[i], shaderRow: NO_SHADER_ROW };
	s.markChanged(i, Changed.Paint);
	return n;
}

export function shaderOf(this s: Scene2D, i: int32): int32 {
	const row: int32 = s.paints[i].shaderRow;
	return row == NO_SHADER_ROW ? NO_SHADER : s.shaderUses[row];
}

export function shaderTexturesAt(this s: Scene2D, i: int32): AppTexture[] {
	const row: int32 = s.paints[i].shaderRow;
	const out: AppTexture[] = [];
	if (row == NO_SHADER_ROW) { return out; }
	const count: int32 = shaderTextureCount(s.shaderUses[row]);
	for (let t: int32 = 0; t < count; t++) {
		out.push(readAppTexture(s.shaderBlocks, row, count, t));
	}
	return out;
}

export function shaderBlockAt(this s: Scene2D, i: int32): int32 {
	const row: int32 = s.paints[i].shaderRow;
	return row == NO_SHADER_ROW ? 0 : row * SHADER_BLOCK_FLOATS;
}
