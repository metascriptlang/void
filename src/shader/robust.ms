// Tint's robustness transform (dawn da6952f30, src/tint/lang/core/ir/transform/robustness.cc,
// ClampAccessIndices): every index into a vector, matrix or array becomes min(u32(index), last),
// reads and writes alike, unless its range already fits (integer_range_analysis.cc: literals and
// `% n`), so a shader stays inside what it indexes on every backend, Metal's included. Its
// ClampTextureCallArgs (robustness.cc:357-435) does the same for a texel load: layer, level and
// sample index first, then the coordinates against the size at the clamped level. A literal 0
// always fits and keeps its text.

import {
	BinaryOp,
	ExprKind,
	Intrinsic,
	ResourceKind,
	ScalarKind,
	ShaderExpr,
	ShaderModule,
	ShaderStmt,
	ShaderType,
	ShaderTypeKind,
	TextureShape,
	binaryOf,
	exprOf,
	indexCount,
	intrinsicOf,
	isArrayTexture,
	literal,
	scalarType,
	vectorType,
} from "./ir";
import { exprWith, functionWith, moduleWith, stmtWith } from "./ir/copy";
import { hasCallOrEffect } from "./irWalk";

function u32Literal(value: int32): ShaderExpr {
	return literal(scalarType(ScalarKind.U32), value as float64);
}

function knownMax(index: ShaderExpr): float64 {
	if (index.kind == ExprKind.Literal && index.value >= 0.0) { return index.value; }
	const remainder = index.kind == ExprKind.Binary && index.binary == BinaryOp.Mod &&
		index.type.kind == ShaderTypeKind.Scalar && index.type.scalar == ScalarKind.U32 &&
		index.operands[1].kind == ExprKind.Literal && index.operands[1].value >= 1.0;
	return remainder ? index.operands[1].value - 1.0 : -1.0;
}

function u32Like(t: ShaderType): ShaderType {
	return t.kind == ShaderTypeKind.Vector ? vectorType(ScalarKind.U32, t.rows) :
		scalarType(ScalarKind.U32);
}

function asU32Like(e: ShaderExpr): ShaderExpr {
	if (e.type.scalar == ScalarKind.U32) { return e; }
	return exprOf(ExprKind.Convert, u32Like(e.type), -1, [e]);
}

function lastOf(count: ShaderExpr): ShaderExpr {
	let one = u32Literal(1);
	if (count.type.kind == ShaderTypeKind.Vector) {
		let ones: ShaderExpr[] = [];
		for (let i = 0; i < count.type.rows; i++) { ones.push(u32Literal(1)); }
		one = exprOf(ExprKind.Construct, count.type, -1, ones);
	}
	return binaryOf(BinaryOp.Sub, count.type, count, one);
}

function below(x: ShaderExpr, last: ShaderExpr): ShaderExpr {
	return intrinsicOf(Intrinsic.Min, last.type, [asU32Like(x), last]);
}

function countOf(op: Intrinsic, resource: ShaderExpr): ShaderExpr {
	return intrinsicOf(op, scalarType(ScalarKind.U32), [resource]);
}

function isZero(e: ShaderExpr): boolean {
	return e.kind == ExprKind.Literal && e.value == 0.0;
}

function copyOf(e: ShaderExpr): ShaderExpr {
	return exprWith(e, e.operands.map((o) => copyOf(o)));
}

function withoutSamplerPositions(operands: ShaderExpr[]): int32[] {
	let at: int32[] = [];
	for (let i = 0; i < operands.length; i++) {
		if (operands[i].type.kind != ShaderTypeKind.Sampler) { at.push(i); }
	}
	return at;
}

function clampedLevel(level: ShaderExpr, texture: ShaderExpr): ShaderExpr {
	return below(level, texture.type.shape == TextureShape.D1 ? u32Literal(0) :
		lastOf(countOf(Intrinsic.TextureNumLevels, texture)));
}

function clampTexel(c: ShaderExpr): void {
	const at = withoutSamplerPositions(c.operands);
	const texture = c.operands[at[0]];
	const t = texture.type;
	let sizeOperands = [texture];
	for (const o of c.operands) {
		if (o.type.kind == ShaderTypeKind.Sampler) { sizeOperands.push(o); }
	}
	let next = 2;
	if (isArrayTexture(t)) {
		const layer = c.operands[at[next]];
		if (!isZero(layer)) {
			c.operands[at[next]] = below(layer,
				lastOf(countOf(Intrinsic.TextureNumLayers, texture)));
		}
		next += 1;
	}
	if (t.kind == ShaderTypeKind.Texture && t.shape == TextureShape.Multisampled2d) {
		const sample = c.operands[at[next]];
		if (!isZero(sample)) {
			const samples = intrinsicOf(Intrinsic.TextureNumSamples,
				scalarType(ScalarKind.I32), [texture]);
			c.operands[at[next]] = below(sample, lastOf(asU32Like(samples)));
		}
	} else if (t.kind == ShaderTypeKind.Texture) {
		const level = c.operands[at[next]];
		if (hasCallOrEffect(level)) {
			throw new Error("internal: a texel load whose level calls a function passed irErrors");
		}
		if (!isZero(level)) { c.operands[at[next]] = clampedLevel(level, texture); }
		sizeOperands.push(copyOf(c.operands[at[next]]));
	}
	const coordinate = c.operands[at[1]];
	const size = intrinsicOf(Intrinsic.TextureDimensions, u32Like(coordinate.type),
		sizeOperands);
	c.operands[at[1]] = below(coordinate, lastOf(size));
}

function clampDimensionsLevel(c: ShaderExpr): void {
	const at = withoutSamplerPositions(c.operands);
	if (at.length < 2) { return; }
	const texture = c.operands[at[0]];
	const level = c.operands[at[1]];
	if (texture.type.kind != ShaderTypeKind.Texture || isZero(level)) { return; }
	c.operands[at[1]] = clampedLevel(level, texture);
}

function clampIndex(m: ShaderModule, c: ShaderExpr): void {
	const base = c.operands[0];
	const count = indexCount(base.type);
	if (count > 0) {
		const max = knownMax(c.operands[1]);
		if (max < 0.0 || max > ((count - 1) as float64)) {
			c.operands[1] = below(c.operands[1], u32Literal(count - 1));
		}
	} else if (base.kind == ExprKind.Resource &&
		m.resources[base.index].kind == ResourceKind.StorageBuffer) {
		// WebGPU binds at least one element, so the length less one is an index.
		c.operands[1] = below(c.operands[1], lastOf(countOf(Intrinsic.ArrayLength, base)));
	}
}

function clampedExpr(m: ShaderModule, e: ShaderExpr): ShaderExpr {
	let c = exprWith(e, e.operands.map((o) => clampedExpr(m, o)));
	if (e.kind == ExprKind.Index) { clampIndex(m, c); }
	if (e.kind == ExprKind.Intrinsic && e.intrinsic == Intrinsic.TextureLoad) { clampTexel(c); }
	if (e.kind == ExprKind.Intrinsic && e.intrinsic == Intrinsic.TextureDimensions) {
		clampDimensionsLevel(c);
	}
	return c;
}

function clampedStmts(m: ShaderModule, stmts: ShaderStmt[]): ShaderStmt[] {
	return stmts.map((s) => {
		let c = stmtWith(s, (nested) => clampedStmts(m, nested));
		c.target = clampedExpr(m, s.target);
		c.expr = clampedExpr(m, s.expr);
		return c;
	});
}

// A module whose functions clamp their indices; everything else is shared with `m`, which is
// left as it was.
export function robust(m: ShaderModule): ShaderModule {
	return moduleWith(m, m.functions.map((f) => functionWith(f, clampedStmts(m, f.body))));
}
