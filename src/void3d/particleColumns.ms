// The GPU target's particles drawn where they live (ledger ~/metascript/.wt/traces/void-particles/
// gpu-executor.md R5): each instance reads the columns of the slot the alive list holds for it, as
// Unity VFX Graph's output reads index = indirectBuffer[instance] (VFXParticleCommon.template:162
// @09e812d); no pass copies the particles into instance rows. The slot arrives as an instance-rate
// uint32 attribute over the alive list, as void3d's resident rows do (doorVertexStorageCheck.ms),
// because the door refuses instance_index and vertex_index under an indirect draw (docs/GPU.md).

import { Column } from "../particles/simBlocks";
import { AGE, LIFETIME, POS_X, POS_Y, POS_Z } from "../particles/columns";
import { VertexParams } from "./shader3d";
import { shaderModule, shaderProgramRegister } from "../shader/program";
import {
	Vec2f, Vec3f, Vec4f, access, binding, builtin, max, vec2i, vec2u, vec3f, vec4f,
} from "../shader/std";
import { doorLayout } from "../gpu/doorGpu.ms";

export struct ColumnsParams {
	// x the columns' stride, y the quad's width in world units.
	shape: Vec4f;
	// The colour at birth; alpha falls to 0 over the particle's lifetime.
	color: Vec4f;
}

export struct ColumnsInput {
	// The quad corner in [-0.5, 0.5], per vertex.
	corner: Vec2f;
	// The particle's slot in the columns, per instance.
	slot: uint32;
}

export struct ColumnsVaryings {
	particleColor: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct ColumnsFragmentInput {
	particleColor: Vec4f;
}

export struct ColumnsBindings {
	@binding(0) vertexParams: VertexParams;
	@binding(1) columnsParams: ColumnsParams;
	@binding(0) @access(read) columns: Column[];
}

function cell(column: int32, stride: uint32, slot: uint32): uint32 {
	return vec2u(vec2i(column, 0)).x * stride + slot;
}

export function particleColumnsVs(input: ColumnsInput, b: ColumnsBindings): ColumnsVaryings {
	const slot = input.slot;
	const stride = vec2u(vec2i(b.columnsParams.shape.x as int32, 0)).x;
	const root: Vec3f = vec3f(
		b.columns[cell(POS_X, stride, slot)].v, b.columns[cell(POS_Y, stride, slot)].v,
		b.columns[cell(POS_Z, stride, slot)].v,
	);
	const corner = input.corner;
	const width = b.columnsParams.shape.y;
	const world = root + b.vertexParams.cameraRight.xyz * (corner.x * width) +
		b.vertexParams.cameraUp.xyz * (corner.y * width);
	const lifetime = b.columns[cell(LIFETIME, stride, slot)].v;
	const left: float32 = 1.0 - b.columns[cell(AGE, stride, slot)].v / max(lifetime, 0.000001);
	const c = b.columnsParams.color;
	return {
		particleColor: vec4f(c.x, c.y, c.z, c.w * max(left, 0.0)),
		clip: b.vertexParams.viewProj * vec4f(world, 1.0),
	};
}

export function particleColumnsFs(input: ColumnsFragmentInput): Vec4f {
	return input.particleColor;
}

shaderModule(particleColumns, particleColumnsVs, particleColumnsFs);

const particleColumnsProgram = shaderProgramRegister(particleColumnsModule, doorLayout([
	{ location: 0, format: "float32x2", buffer: 0 },
	{ location: 1, format: "uint32", buffer: 1 },
], ["vertex", "instance"]));

export function columnsProgram(): int32 { return particleColumnsProgram; }

// The corners of the quad one particle draws, as the index buffer QUAD_INDICES walks them.
export const COLUMNS_QUAD_CORNERS: float32[8] = [-0.5, -0.5, 0.5, -0.5, 0.5, 0.5, -0.5, 0.5];
export const COLUMNS_QUAD_INDICES: uint16[6] = [0, 1, 2, 0, 2, 3];
