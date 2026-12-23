import {
	AssignOp,
	Builtin,
	ExprKind,
	Interpolation,
	IoDirection,
	Sampling,
	ShaderIo,
	ShaderStage,
	ShaderStmt,
	rootOf,
} from "../ir";
import { ioLocation } from "../irWalk";
import { glslInterpolation, glslSampling } from "../spelling";
import { GlslPrinter } from "./glslPrinter";

function pixelPositionName(this p: GlslPrinter): string {
	if (p.pixelPosition == "") { p.pixelPosition = p.claim(p.globals, "pixelPosition"); }
	return p.pixelPosition;
}

function builtinRead(this p: GlslPrinter, io: ShaderIo): [string, string] {
	const desktop = (name: string, typeText: string): [string, string] =>
		p.es ? [p.fail(io.builtin.toString() + ": GLSL ES 3.00 has no " + name), ""] :
			[name, typeText];
	return match (io.builtin) {
		Builtin.VertexIndex => ["gl_VertexID", "int"],
		Builtin.InstanceIndex => ["gl_InstanceID", "int"],
		Builtin.Position => [p.stage == ShaderStage.Vertex ? "gl_Position" : p.pixelPositionName(),
			"vec4"],
		Builtin.FrontFacing => ["gl_FrontFacing", "bool"],
		Builtin.FragDepth => ["gl_FragDepth", "float"],
		Builtin.LocalInvocationId => ["gl_LocalInvocationID", "uvec3"],
		Builtin.LocalInvocationIndex => ["gl_LocalInvocationIndex", "uint"],
		Builtin.GlobalInvocationId => ["gl_GlobalInvocationID", "uvec3"],
		Builtin.WorkgroupId => ["gl_WorkGroupID", "uvec3"],
		Builtin.NumWorkgroups => ["gl_NumWorkGroups", "uvec3"],
		Builtin.SampleIndex => desktop("gl_SampleID", "int"),
		Builtin.PrimitiveIndex => desktop("gl_PrimitiveID", "int"),
		Builtin.SampleMask => desktop(io.direction == IoDirection.In ? "gl_SampleMaskIn[0]" :
			"gl_SampleMask[0]", "int"),
		Builtin.None => [p.fail("io '" + io.name + "' is no builtin"), ""],
	};
}

export function ioText(this p: GlslPrinter, index: int32): string {
	const io = p.module.ios[index];
	if (io.stage != p.stage) {
		return p.fail("io '" + io.name + "' belongs to the " + io.stage.toString() + " stage");
	}
	if (io.builtin == Builtin.None) { return p.ioNames[index]; }
	const [name, typeText] = p.builtinRead(io);
	return p.converted(name, typeText, io.type);
}

export function assignmentText(this p: GlslPrinter, s: ShaderStmt): string {
	const root = rootOf(s.target);
	if (root.kind == ExprKind.BlockMember) {
		return p.fail("uniform block '" + p.module.resources[root.index].name + "' written");
	}
	const io: ShaderIo | null = root.kind == ExprKind.Io ? p.module.ios[root.index] : null;
	if (io !== null && io.direction == IoDirection.In) {
		return p.fail("io '" + io.name + "' is a stage input, which GLSL only reads");
	}
	if (io !== null && io.builtin == Builtin.SampleMask) {
		if (s.target.kind != ExprKind.Io || s.assign != AssignOp.Set) {
			return p.fail("SampleMask written other than whole by '='");
		}
		return p.builtinRead(io)[0] + " = int(" + p.expr(s.expr) + ")";
	}
	const target = p.expr(s.target);
	return s.assign == AssignOp.Mod ? target + " = " + p.remainder(s.target, s.expr) :
		p.compound(target, s);
}

function interpolation(this p: GlslPrinter, io: ShaderIo): string {
	if (p.es && io.interpolation == Interpolation.Linear) {
		return p.fail("io '" + io.name + "' is linear, which GLSL ES 3.00 has not");
	}
	if (p.es && io.sampling == Sampling.Sample) {
		return p.fail("io '" + io.name + "' is per sample, which GLSL ES 3.00 has not");
	}
	return glslInterpolation(io.interpolation) + glslSampling(io.sampling);
}

export function ioDeclarations(this p: GlslPrinter): string {
	const m = p.module;
	let text = "";
	let ordinals = [0, 0];
	for (let i = 0; i < m.ios.length; i++) {
		const io = m.ios[i];
		if (io.stage != p.stage || io.builtin != Builtin.None) { continue; }
		if (p.stage == ShaderStage.Compute) {
			return p.fail("compute io '" + io.name + "' is no builtin");
		}
		const way = io.direction == IoDirection.In ? 0 : 1;
		const location = ioLocation(io, ordinals[way]);
		ordinals[way] += 1;
		const varying = p.stage == ShaderStage.Vertex ? way == 1 : way == 0;
		const placed = !varying || !p.es ? "layout(location = " + String(location) + ") " : "";
		const storage = way == 0 ? "in " : "out ";
		text += placed + (varying ? p.interpolation(io) : "") + storage +
			p.declaration(io.type, p.ioNames[i]) + ";\n";
	}
	return text;
}
