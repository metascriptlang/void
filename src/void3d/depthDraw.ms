// The depth-only passes' programs and their draws: a shadow map's from its light, the ambient
// occlusion's from the camera.
import {
	MOVING_COLOR_KEY, Program, ProgramKey, ProgramError, castIn, movingBase, programRow,
	uniformBlockLength, withStoredJoints,
} from "./gpu3d";
import { PixelFormat } from "../gpu/door";
import { RenderState } from "../gpu/state";
import { TargetLayout } from "../gpu/target";
import { Material, UniformBlock } from "./material";
import { familyOf, programFor } from "./appMaterial";
import {
	DrawContext, DrawItem, NO_SCENE_TEXTURE, drawnFor, drawBatchWith, drawItemWith, endListRows,
	stageListRows,
} from "./draw";

export const DEPTH_LAYOUT: TargetLayout = {
	color0: PixelFormat.None,
	color1: PixelFormat.None,
	color2: PixelFormat.None,
	color3: PixelFormat.None,
	depth: PixelFormat.Depth,
	sampleCount: 1,
};

// Both are indexed like the context's materials; `checked` is resolve's per-call memo.
export struct DepthPrograms {
	keys: Vec<ProgramKey>;
	checked: Vec<boolean>;
}

export function none(this typeof DepthPrograms): DepthPrograms { return { keys: [], checked: [] }; }

// Finds the depth program of each material that `draws` keeps an item of, and answers how many
// items that is.
export function resolve(
	this ref programs: DepthPrograms,
	context: DrawContext,
	items: Readonly<Span<DrawItem>>,
	draws: (item: Readonly<DrawItem>, material: Readonly<Material>) => boolean,
): Result<int32, ProgramError> {
	const materials: int32 = context.materials.length as int32;
	while ((programs.keys.length as int32) < materials) {
		programs.keys.push(ProgramKey.of(Program.Lit));
		programs.checked.push(false);
	}
	for (let m = 0; m < materials; m++) { programs.checked[m] = false; }
	let count: int32 = 0;
	for (let i = 0; i < (items.length as int32); i++) {
		const at: int32 = items[i].material.index;
		if (!draws(items[i], context.materials[at])) { continue; }
		if (!programs.checked[at]) {
			programs.keys[at] = try depthProgram(context, at);
			programs.checked[at] = true;
		}
		count = count + 1;
	}
	return Result.ok(count);
}

// A colour key drops texels of a material that cuts no alpha, whose block then holds 0 as its
// threshold.
function dropsKeyedTexels(context: DrawContext, program: ProgramKey, block: UniformBlock): boolean {
	if (!program.uvTransform || block.length == 0) { return false; }
	const keyed: int32 = movingBase(program) + MOVING_COLOR_KEY + 3;
	return context.uniforms.values[block.offset + keyed] > 0.0;
}

export function depthProgram(
	context: DrawContext, material: int32,
): Result<ProgramKey, ProgramError> {
	const drawn: ProgramKey = context.materials[material].program;
	const block: UniformBlock = context.materials[material].uniforms;
	const family: int32 = context.materials[material].appFamily;
	const cuts: boolean = drawn.cutout || dropsKeyedTexels(context, drawn, block);
	const cast: ProgramKey = try castIn({ ...drawn, cutout: cuts });
	const key: ProgramKey = cast.withStoredJoints(family);
	if (family != 0 && familyOf(family).programFor(programRow(key)) < 0) {
		return Result.err(ProgramError.AppMaterialRow);
	}
	if (block.length > 0 && block.length < uniformBlockLength(key, block.slot)) {
		return Result.err(ProgramError.BlockShort);
	}
	return Result.ok(key);
}

// The key `item` casts with, `keys` being indexed like the context's materials.
export function keyFor(keys: Readonly<Span<ProgramKey>>, item: Readonly<DrawItem>): ProgramKey {
	return drawnFor(keys[item.material.index], false, item.morph !== null);
}

// The items of `order` into the open pass, neighbours that differ only in world as one draw, each
// with its key of `keys` (keyFor).
export function drawDepths(
	context: DrawContext,
	items: Readonly<Span<DrawItem>>,
	order: Readonly<Span<int32>>,
	keys: Readonly<Span<ProgramKey>>,
	globals: Readonly<Span<UniformBlock>>,
	stateOf: (material: Readonly<Material>) => RenderState,
	targets: TargetLayout = DEPTH_LAYOUT,
): void {
	stageListRows(context, items, order);
	let i: int32 = 0;
	for (let batch = 0; batch < (context.listCounts.length as int32); batch++) {
		const first: int32 = order[i];
		const program: ProgramKey = keyFor(keys, items[first]);
		const state: RenderState = stateOf(context.materials[items[first].material.index]);
		const end: int32 = i + context.listCounts[batch];
		if (end - i == 1) {
			drawItemWith(context, items[first], program, state, targets, globals, NO_SCENE_TEXTURE);
		} else {
			drawBatchWith(context, items, order[i..end], program, state, targets, globals, NO_SCENE_TEXTURE);
		}
		i = end;
	}
	endListRows(context);
}
