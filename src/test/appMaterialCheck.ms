import { shaderBuild, shaderModuleOf } from "../shader/program";
import { glslSegmentIr } from "../shader/emit";
import { Vec4f } from "../shader/std";
import { uniformSlotMask } from "../gpu/door";
import { LitShaded, VertexWorld } from "../void3d/shader3d";
import { Program } from "../void3d/program";
import { ProgramKey, Preset, doorProgram } from "../void3d/gpu3d";
import { AppMaterialFamily, appMaterial, appMaterialFamily, blockSlot, programFor, rowIndexOf } from "../void3d/appMaterial";

struct TintBlock {
	tint: Vec4f;
}

struct TintBindings {
	tintParams: TintBlock;
}

function tinted(lit: LitShaded, b: TintBindings): LitShaded {
	return { color: lit.color * b.tintParams.tint, uv: lit.uv, noise: lit.noise };
}

appMaterial(tintedFamily, ["litTextured", "litTexturedCutout"], [tinted]);

struct LiftBlock {
	lift: Vec4f;
}

struct LiftBindings {
	liftParams: LiftBlock;
}

// Godot's vertex(): moved in world space before projection, by more the higher it sits in its model.
function lifted(v: VertexWorld, b: LiftBindings): VertexWorld {
	return { local: v.local, position: v.position + b.liftParams.lift.xyz * v.local.y, normal: v.normal };
}

// A skinned row is not named: its programs take all eight uniform slots (appMaterial.ms
// blockSlot), so a segment block has none left.
appMaterial(liftedFamily, ["lit", "pixelArtLit", "litTextured", "pixelArtLitTextured"], [lifted]);

test "a family holds one program per row it names, in that order" {
	assert tintedFamily.rows.length == 2;
	assert tintedFamily.rows[0] == rowIndexOf("litTextured");
	assert tintedFamily.rows[1] == rowIndexOf("litTexturedCutout");
	assert tintedFamily.programFor(rowIndexOf("litTextured")) == tintedFamily.programs[0];
	assert tintedFamily.programFor(rowIndexOf("lit")) == -1;
}

test "each program adds the segment's block beside the stock row's blocks" {
	const stock = doorProgram(ProgramKey.of(Program.LitTextured));
	const app = tintedFamily.programs[0];
	assert app != stock;
	const added: uint32 = uniformSlotMask(app) & ~uniformSlotMask(stock);
	assert added != 0, "the tint block takes a slot the stock program leaves free";
	assert (uniformSlotMask(stock) & ~uniformSlotMask(app)) == 0, "every stock block stays";
}

test "the segments' block takes one slot the stock rows leave free" {
	const slot: int32 = tintedFamily.blockSlot();
	const stock: uint32 = uniformSlotMask(doorProgram(ProgramKey.of(Program.LitTextured)));
	assert slot >= 0 && (stock & ((1 as uint32) << (slot as uint32))) == 0;
	assert (uniformSlotMask(tintedFamily.programs[1]) & ((1 as uint32) << (slot as uint32))) != 0;
}

when (voidDummy) {
	import { doorSetup, doorShutdown } from "../gpu/doorGpu.ms";
	import { livePipelines } from "../gpu/door";
	import { PipelineCache, empty, pipelineFor, closePipelines } from "../gpu/pipeline";
	import { RenderState } from "../gpu/state";
	import { SWAPCHAIN_LAYOUT } from "../gpu/target";
	import { VertexLayout, doorLayout } from "../void3d/gpu3d";

	test "a family program builds a pipeline on the stock layout, once" {
		doorSetup(null, null, 2, 5, 1);
		const cache: PipelineCache = PipelineCache.empty();
		const layout: int32 = doorLayout(VertexLayout.LitTextured);
		const first: uint32 = pipelineFor(cache, tintedFamily.programs[0], layout, true,
			RenderState.defaults(), SWAPCHAIN_LAYOUT);
		const built: int32 = livePipelines();
		const again: uint32 = pipelineFor(cache, tintedFamily.programs[0], layout, true,
			RenderState.defaults(), SWAPCHAIN_LAYOUT);
		assert first != 0 && again == first && livePipelines() == built;
		closePipelines(cache);
		doorShutdown();
	}
}

test "a VertexWorld segment links into the core and pixel-art lit rows with its block" {
	assert liftedFamily.programs.length == 4;
	const slot: int32 = liftedFamily.blockSlot();
	for (let k = 0; k < 4; k++) {
		assert (uniformSlotMask(liftedFamily.programs[k]) & ((1 as uint32) << (slot as uint32))) != 0;
	}
}
