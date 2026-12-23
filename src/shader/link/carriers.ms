import {
	ExprKind,
	Interpolation,
	IoDirection,
	ScalarKind,
	ShaderExpr,
	ShaderFunction,
	ShaderIo,
	ShaderModule,
	ShaderStage,
	ShaderType,
	ShaderTypeKind,
	sameShaderType,
} from "../ir";
import { stmtExprs } from "../irWalk";
import { suffixed } from "../names";

export struct Reader {
	effect: string;
	functionIndex: int32;
}

export function writesCarrier(f: ShaderFunction): boolean {
	return !sameShaderType(f.params[0].type, f.result);
}

function markCarried(e: ShaderExpr, read: boolean[]): void {
	const carried = e.kind == ExprKind.Field ? e.operands[0] : e;
	if (carried.kind == ExprKind.Param && carried.index == 1) {
		for (let k = 0; k < read.length; k++) {
			if (e.kind != ExprKind.Field || k == e.index) { read[k] = true; }
		}
		return;
	}
	for (const o of e.operands) { markCarried(o, read); }
}

function carriedReads(m: ShaderModule, f: ShaderFunction): boolean[] {
	let read = m.structs[f.params[1].type.structIndex].members.map((_) => false);
	stmtExprs(f.body, (e) => markCarried(e, read));
	return read;
}

export class Carrier {
	struct: int32 = -1;
	writers: string[] = [];
	read: boolean[] = [];
	outs: int32[] = [];
	ins: int32[] = [];
}

function carrierOf(m: ShaderModule, carriers: Carrier[], struct: int32): Carrier {
	const held = carriers.find((c) => c.struct == struct);
	if (held != null) { return held; }
	let c = new Carrier();
	c.struct = struct;
	c.read = m.structs[struct].members.map((_) => false);
	carriers.push(c);
	return c;
}

function isVarying(t: ShaderType): boolean {
	return (t.kind == ShaderTypeKind.Scalar || t.kind == ShaderTypeKind.Vector) &&
		t.scalar != ScalarKind.Bool;
}

function varyingIo(
	name: string,
	type: ShaderType,
	stage: ShaderStage,
	direction: IoDirection,
): ShaderIo {
	let io = new ShaderIo();
	io.name = name;
	io.stage = stage;
	io.direction = direction;
	io.type = type;
	io.interpolation = type.scalar == ScalarKind.F32 ? Interpolation.Perspective :
		Interpolation.Flat;
	return io;
}

export function addVaryings(m: ShaderModule, c: Carrier): Result<void, string> {
	const s = m.structs[c.struct];
	for (const f of s.members) {
		if (!isVarying(f.type)) {
			return Result.err("link: carrier '" + s.name + "' field '" + f.name + "' is no " +
				"numeric scalar or vector, which a varying is");
		}
		const name = suffixed(f.name, m.ios.map((io) => io.name));
		c.outs.push(m.ios.length as int32);
		m.ios.push(varyingIo(name, f.type, ShaderStage.Vertex, IoDirection.Out));
		c.ins.push(m.ios.length as int32);
		m.ios.push(varyingIo(name, f.type, ShaderStage.Fragment, IoDirection.In));
	}
	return Result.ok(null);
}

export function unwrittenReads(m: ShaderModule, carriers: Carrier[], readers: Reader[]):
	Result<void, string> {
	for (const reader of readers) {
		const g = m.functions[reader.functionIndex];
		const c = carrierOf(m, carriers, g.params[1].type.structIndex);
		const unwritten = carriedReads(m, g).findIndex((r) => r);
		if (c.writers.length == 0 && unwritten >= 0) {
			const s = m.structs[c.struct];
			return Result.err("link: effect '" + reader.effect + "' reads varying '" +
				s.members[unwritten].name + "' of carrier '" + s.name + "', which no vertex " +
				"segment writes");
		}
	}
	return Result.ok(null);
}

export function registerCarrier(
	m: ShaderModule,
	carriers: Carrier[],
	readers: Reader[],
	effect: string,
	index: int32,
	phase: string,
	atVertexSite: boolean,
): Result<void, string> {
	const g = m.functions[index];
	const writes = writesCarrier(g);
	if (!writes && g.params.length != 2) { return Result.ok(null); }
	const struct = writes ? g.result.structIndex : g.params[1].type.structIndex;
	if (writes != atVertexSite) {
		return Result.err("link: effect '" + effect + "' " + (writes ? "writes" : "reads") +
			" carrier '" + m.structs[struct].name + "' at phase '" + phase + "', which is no " +
			(writes ? "vertex" : "fragment") + " hook site");
	}
	let c = carrierOf(m, carriers, struct);
	if (writes) {
		c.writers.push(effect);
		return Result.ok(null);
	}
	const read = carriedReads(m, g);
	for (let k = 0; k < read.length; k++) { c.read[k] = c.read[k] || read[k]; }
	readers.push({ effect: effect, functionIndex: index });
	return Result.ok(null);
}
