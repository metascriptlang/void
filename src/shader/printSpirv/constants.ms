import { ScalarKind, ShaderType, ShaderTypeKind, scalarType, vectorType } from "../ir";
import { Op } from "./instructions";
import { f32Bits, wordOf } from "./literals";
import { Spirv, constant, fail, scalarTypeId, wordConstant } from "./spirv";
import { typeId } from "./types";
import { typed } from "./code";

export function boolConstant(this p: Spirv, value: boolean): int32 {
	return p.constant(value ? "true" : "false", value ? Op.ConstantTrue : Op.ConstantFalse,
		p.scalarTypeId(ScalarKind.Bool), []);
}

export function scalarConstant(this p: Spirv, s: ScalarKind, v: float64): int32 {
	if (s == ScalarKind.Bool) { return p.boolConstant(v != 0.0); }
	const type = p.scalarTypeId(s);
	if (s == ScalarKind.F32) {
		const bits = f32Bits(v);
		if (bits < 0.0) { return p.fail("a literal outside the f32 range"); }
		return p.wordConstant(type, wordOf(bits));
	}
	const low = s == ScalarKind.I32 ? -2147483648.0 : 0.0;
	const high = s == ScalarKind.I32 ? 2147483647.0 : 4294967295.0;
	if (v < low || v > high || v != Math.floor(v)) {
		return p.fail("a " + s.toString() + " literal outside its range");
	}
	return p.wordConstant(type, wordOf(v));
}

function isConstant(this p: Spirv, id: int32): boolean {
	return p.constantIds.includes(id);
}

function flattened(this p: Spirv, parts: int32[]): int32[] {
	let out: int32[] = [];
	for (const x of parts) {
		const at = p.compositeIds.findIndex((c) => c == x);
		if (at < 0) {
			out.push(x);
			continue;
		}
		for (const y of p.compositeParts[at]) { out.push(y); }
	}
	return out;
}

export function composite(this p: Spirv, t: ShaderType, parts: int32[]): int32 {
	const type = p.typeId(t);
	if (!parts.some((x) => !p.isConstant(x))) {
		const vector = t.kind == ShaderTypeKind.Vector;
		const flat = vector ? p.flattened(parts) : parts;
		if (!vector || flat.length == t.rows) {
			const id = p.constant("k" + String(type) + ":" + flat.map((n) => String(n)).join(","),
				Op.ConstantComposite, type, flat);
			if (!p.compositeIds.includes(id)) {
				p.compositeIds.push(id);
				p.compositeParts.push(flat);
			}
			return id;
		}
	}
	return p.typed(Op.CompositeConstruct, type, parts);
}

export function splat(this p: Spirv, t: ShaderType, part: int32): int32 {
	if (t.kind != ShaderTypeKind.Vector) { return part; }
	let parts: int32[] = [];
	for (let i: int32 = 0; i < t.rows; i++) { parts.push(part); }
	return p.composite(t, parts);
}

export function literalId(this p: Spirv, t: ShaderType, v: float64): int32 {
	return match (t.kind) {
		ShaderTypeKind.Scalar => p.scalarConstant(t.scalar, v),
		ShaderTypeKind.Vector => p.splat(t, p.scalarConstant(t.scalar, v)),
		ShaderTypeKind.Void | ShaderTypeKind.Matrix | ShaderTypeKind.Array |
			ShaderTypeKind.RuntimeArray | ShaderTypeKind.Struct | ShaderTypeKind.Texture |
			ShaderTypeKind.Sampler | ShaderTypeKind.StorageTexture | ShaderTypeKind.Atomic |
			ShaderTypeKind.ExchangeResult | ShaderTypeKind.ModfResult |
			ShaderTypeKind.FrexpResult => p.fail("a literal of a " + t.kind.toString()),
	};
}

export function shaped(s: ScalarKind, rows: int32): ShaderType {
	return rows == 1 ? scalarType(s) : vectorType(s, rows);
}

export function isNumeric(t: ShaderType): boolean {
	return t.kind == ShaderTypeKind.Scalar || t.kind == ShaderTypeKind.Vector;
}

export function rowsOf(t: ShaderType): int32 {
	return t.kind == ShaderTypeKind.Vector ? t.rows : 1;
}
