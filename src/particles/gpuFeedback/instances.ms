import { scaled } from "../shapeBlock";
import { VisualRows, throughRows, visualUv } from "../visual";
import { shaderModule } from "../../shader/program";
import { GPUShaderModuleDescriptor } from "../../webgpu/types.ms";
import { Vec4f, binding, builtin, vec4f } from "../../shader/std";
import { SlotInput, seedOf } from "./slot";

export struct VisualSlotBindings {
	@binding(0) rows: VisualRows;
}

// One Program.ParticleVisual instance, as gpuDraw.ms simVisualsCs writes it; a slot with no
// particle is a quad of no size, as Godot's particles_copy.glsl leaves an inactive one.
export struct VisualOutput {
	i0: Vec4f;
	i1: Vec4f;
	i2: Vec4f;
	i3: Vec4f;
	i4: Vec4f;
	i5: Vec4f;
	i6: Vec4f;
	i7: Vec4f;
	i8: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct NoVisualFragment {
	i0: Vec4f;
	i1: Vec4f;
	i2: Vec4f;
	i3: Vec4f;
	i4: Vec4f;
	i5: Vec4f;
	i6: Vec4f;
	i7: Vec4f;
	i8: Vec4f;
}

export const VISUAL_VARYINGS: string = "i0 i1 i2 i3 i4 i5 i6 i7 i8";

export function undrawnVisualFs(input: NoVisualFragment): Vec4f { return input.i0; }

export function slotVisualVs(input: SlotInput, b: VisualSlotBindings): VisualOutput {
	const shown: float32 = input.hadSpeed.w >= 0.0 ? 1.0 : 0.0;
	const at = throughRows(input.hadMotion.xyz, 1.0, b.rows.toX, b.rows.toY, b.rows.toZ);
	const move = throughRows(
		scaled(input.hadMoved.xyz, b.rows.sheet.w), 0.0, b.rows.toX, b.rows.toY, b.rows.toZ,
	);
	return {
		i0: vec4f(at, input.hadSize.x * shown),
		i1: vec4f(input.hadSize.y * shown, b.rows.anchor.x, b.rows.anchor.y, input.hadTurn.z),
		i2: visualUv(
			b.rows.shape, b.rows.tile, b.rows.sheet, seedOf(input.hadStart, input.hadTurn),
			input.hadSize.w,
		),
		i3: input.hadColor,
		i4: vec4f(move, b.rows.look.x),
		i5: vec4f(b.rows.look.y, b.rows.look.z, b.rows.look.w, b.rows.scale.x),
		i6: vec4f(b.rows.scale.y, b.rows.scale.z, b.rows.scale.w, b.rows.pull.x),
		i7: vec4f(b.rows.pull.y, b.rows.pull.z, b.rows.right.x, b.rows.right.y),
		i8: vec4f(b.rows.right.z, b.rows.up.x, b.rows.up.y, b.rows.up.z),
		clip: vec4f(0.0, 0.0, 0.0, 1.0),
	};
}

// One Program.Particle instance, as gpuDraw.ms simPointsCs writes it.
export struct PointOutput {
	i0: Vec4f;
	i1: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct NoPointFragment {
	i0: Vec4f;
	i1: Vec4f;
}

export const POINT_VARYINGS: string = "i0 i1";

export function undrawnPointFs(input: NoPointFragment): Vec4f { return input.i0; }

export function slotPointVs(input: SlotInput, b: VisualSlotBindings): PointOutput {
	const shown: float32 = input.hadSpeed.w >= 0.0 ? 1.0 : 0.0;
	return {
		i0: vec4f(
			throughRows(input.hadMotion.xyz, 1.0, b.rows.toX, b.rows.toY, b.rows.toZ),
			input.hadSize.x * shown,
		),
		i1: input.hadColor,
		clip: vec4f(0.0, 0.0, 0.0, 1.0),
	};
}

shaderModule(slotVisual, slotVisualVs, undrawnVisualFs);
shaderModule(slotPoint, slotPointVs, undrawnPointFs);

export function pointStage(): GPUShaderModuleDescriptor { return slotPointModule; }
export function visualStage(): GPUShaderModuleDescriptor { return slotVisualModule; }
