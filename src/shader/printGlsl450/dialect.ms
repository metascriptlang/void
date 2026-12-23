import {
	Builtin,
	IoDirection,
	ShaderEntry,
	ShaderIo,
	ShaderModule,
	ShaderType,
	ShaderTypeKind,
	sameShaderType,
} from "../ir";
import { exchangeSlot, scalarName, vectorPrefix } from "../spelling";

export class Glsl450 {
	module: ShaderModule = new ShaderModule();
	entry: ShaderEntry = new ShaderEntry();
	ioNames: string[] = [];
	structNames: string[] = [];
	structFields: string[][] = [];
	constantNames: string[] = [];
	functionNames: string[] = [];
	paramNames: string[][] = [];
	localNames: string[][] = [];
	workgroupNames: string[] = [];
	exchangeNames: string[] = ["", ""];
	exchangeMakers: string[] = ["", ""];
	splits: ShaderType[] = [];
	splitStructs: string[] = [];
	splitHelpers: string[] = [];
	fn: int32 = -1;
	samplerless: boolean = false;
}

export function broken(message: string): never {
	throw new Error("printGlsl450: " + message);
}

export function splitAt(this p: Glsl450, t: ShaderType): int32 {
	const at = p.splits.findIndex((s) => sameShaderType(s, t)) as int32;
	if (at < 0) { broken("no struct is declared for a " + t.kind.toString()); }
	return at;
}

export function typeName(this p: Glsl450, t: ShaderType): string {
	return match (t.kind) {
		ShaderTypeKind.Scalar => scalarName(t.scalar),
		ShaderTypeKind.Vector => vectorPrefix(t.scalar) + "vec" + String(t.rows),
		ShaderTypeKind.Matrix => t.columns == t.rows ? "mat" + String(t.columns) :
			"mat" + String(t.columns) + "x" + String(t.rows),
		ShaderTypeKind.Array => p.typeName(t.element[0]) + "[" + String(t.length) + "]",
		ShaderTypeKind.Struct => p.structNames[t.structIndex],
		ShaderTypeKind.Atomic => scalarName(t.scalar),
		ShaderTypeKind.ExchangeResult => p.exchangeNames[exchangeSlot(t.scalar)],
		ShaderTypeKind.ModfResult | ShaderTypeKind.FrexpResult => p.splitStructs[p.splitAt(t)],
		_ => { broken("a " + t.kind.toString() + " is no GLSL value type"); },
	};
}

export function isTwoRowMatrix(t: ShaderType): boolean {
	return t.kind == ShaderTypeKind.Matrix && t.rows == 2;
}

export function columnName(member: string, column: int32): string {
	return member + "_col" + String(column);
}

export function declared(this p: Glsl450, t: ShaderType, name: string): string {
	if (t.kind == ShaderTypeKind.Array) {
		return p.typeName(t.element[0]) + " " + name + "[" + String(t.length) + "]";
	}
	return p.typeName(t) + " " + name;
}

function builtinName(io: ShaderIo): string {
	if (io.direction == IoDirection.Out) {
		if (io.builtin == Builtin.FragDepth) { return "gl_FragDepth"; }
		if (io.builtin != Builtin.Position) {
			broken("@builtin " + io.builtin.toString() + " has no GLSL output");
		}
		return "gl_Position";
	}
	return match (io.builtin) {
		Builtin.VertexIndex => "uint(gl_VertexIndex)",
		Builtin.InstanceIndex => "uint(gl_InstanceIndex)",
		Builtin.Position => "gl_FragCoord",
		Builtin.FrontFacing => "gl_FrontFacing",
		Builtin.PrimitiveIndex => "uint(gl_PrimitiveID)",
		Builtin.GlobalInvocationId => "gl_GlobalInvocationID",
		Builtin.LocalInvocationId => "gl_LocalInvocationID",
		Builtin.LocalInvocationIndex => "gl_LocalInvocationIndex",
		Builtin.WorkgroupId => "gl_WorkGroupID",
		Builtin.NumWorkgroups => "gl_NumWorkGroups",
		_ => { broken("@builtin " + io.builtin.toString() + " has no GLSL input"); },
	};
}

export function ioName(this p: Glsl450, index: int32): string {
	const io = p.module.ios[index];
	return io.builtin == Builtin.None ? p.ioNames[index] : builtinName(io);
}
