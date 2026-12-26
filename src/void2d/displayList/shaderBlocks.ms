import { SHADER_BLOCK_FLOATS } from "./rowFields";
import { activeContext } from "./context";
import { growTo } from "./grow";
import { openRow, settleRow } from "./patch";
import { stop } from "../stop";
import { ImageViewId } from "../../gpu/handles";

export const MAX_APP_TEXTURES: int32 = 4;
export const SHADER_TEXTURE_FLOATS: int32 = 3;

export struct AppTexture {
	view: ImageViewId;
	sampler: int32;
}

function blockSlot(): int32 {
	if (!activeContext.limited || activeContext.blockTotal < activeContext.limit.blocks) {
		return activeContext.blockTotal;
	}
	const at: int32 = activeContext.spill.blocks;
	activeContext.spill = { ...activeContext.spill, blocks: at + 1 };
	return at;
}

function textureTail(count: int32): int32 {
	return SHADER_BLOCK_FLOATS - SHADER_TEXTURE_FLOATS * count;
}

// Texture i of a row holding `count`: view low 16 bits, view high 16 bits, sampler index, each
// exact in a float32, which a whole id past 2^24 is not.
export function readAppTexture(
	blocks: Readonly<Span<float32>>, row: int32, count: int32, i: int32,
): AppTexture {
	const at: int32 = row * SHADER_BLOCK_FLOATS + textureTail(count) + i * SHADER_TEXTURE_FLOATS;
	return {
		view: (((blocks[at + 1] as uint32) << 16) | (blocks[at] as uint32)) as ImageViewId,
		sampler: blocks[at + 2] as int32,
	};
}

export function writeAppTexture(
	ref blocks: Vec<float32>, row: int32, count: int32, i: int32, t: AppTexture,
): void {
	const at: int32 = row * SHADER_BLOCK_FLOATS + textureTail(count) + i * SHADER_TEXTURE_FLOATS;
	blocks[at] = (t.view & 0xFFFF) as float32;
	blocks[at + 1] = (t.view >> 16) as float32;
	blocks[at + 2] = t.sampler as float32;
}

export function shaderRowView(row: int32, count: int32, i: int32): ImageViewId {
	return readAppTexture(activeContext.blocks, row, count, i).view;
}

export function shaderRowSampler(row: int32, count: int32, i: int32): int32 {
	return readAppTexture(activeContext.blocks, row, count, i).sampler;
}

export function pushShaderBlock(
	block: Readonly<Span<float32>>, textures: Readonly<Span<AppTexture>>,
): int32 {
	const tail: int32 = textureTail(textures.length as int32);
	if ((textures.length as int32) > MAX_APP_TEXTURES || (block.length as int32) > tail) {
		stop(`a shader block of ${block.length} floats with ${textures.length} ` +
			`textures, past the ${tail} a block row holds before its texture tail`);
	}
	const row: int32 = blockSlot();
	const base: int32 = row * SHADER_BLOCK_FLOATS;
	growTo(activeContext.blocks, base + SHADER_BLOCK_FLOATS);
	openRow(activeContext.blocks, activeContext.sharedBlocks, row, activeContext.limit.blocks,
		SHADER_BLOCK_FLOATS);
	for (let i: int32 = 0; i < SHADER_BLOCK_FLOATS; i++) {
		activeContext.blocks[base + i] = i < (block.length as int32) ? block[i] : 0.0;
	}
	for (let t: int32 = 0; t < (textures.length as int32); t++) {
		writeAppTexture(activeContext.blocks, row, textures.length as int32, t, textures[t]);
	}
	settleRow(activeContext.blocks, SHADER_BLOCK_FLOATS);
	activeContext.blockTotal = activeContext.blockTotal + 1;
	return row;
}
