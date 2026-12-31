import { BinaryOp, ExprKind, Intrinsic, ScalarKind, ShaderExpr, ShaderStage } from "../ir";
import { deviceBinding } from "../layout";
import { applied, dotOf, wide } from "./binary";
import { CpuWriter } from "./cpuWriter";
import { Leaf, literalLeaf } from "./leaf";

function lanes(p: CpuWriter, args: Leaf[][], one: (a: Leaf[]) => Leaf): Leaf[] {
	const width = args.map((a) => a.length as int32).reduce((a, b) => Math.max(a, b), 1);
	const spread = args.map((a) => (a.length < width ? p.heldAll(a) : a));
	const out: Leaf[] = [];
	for (let i = 0; i < width; i++) {
		out.push(one(spread.map((a) => wide(a, i))));
	}
	return out;
}

function math(p: CpuWriter, name: string, args: Leaf[][]): Leaf[] {
	return lanes(p, args, (a) => p.math(name, a));
}

function lengthOf(p: CpuWriter, v: Leaf[]): Leaf {
	const parts = p.heldAll(v);
	return p.math("sqrt", [dotOf(p, parts, parts)]);
}

// Only a varying as it came from the vertex stage has a slope the rasteriser knows.
function slope(p: CpuWriter, field: string, v: Leaf[]): Leaf[] {
	return v.map((leaf) => {
		if (leaf.varying < 0) {
			p.fail("a derivative of what is no plain varying");
			return leaf;
		}
		return p.slope(field, leaf.varying);
	});
}

function resourceBinding(p: CpuWriter, e: ShaderExpr): int32 {
	if (e.kind != ExprKind.Resource) {
		p.fail("a texture or sampler that is no binding");
		return 0;
	}
	return deviceBinding(p.module.resources[e.index]);
}

function sampled(p: CpuWriter, e: ShaderExpr): Leaf[] {
	if (e.operands.length != 3 || p.stage != ShaderStage.Fragment) {
		return p.refused("a texture sample with an offset or outside a fragment");
	}
	const uv = p.heldAll(p.value(e.operands[2]));
	const texture = resourceBinding(p, e.operands[0]);
	return p.sampled(texture, resourceBinding(p, e.operands[1]), uv[0], uv[1]);
}

function scaled(p: CpuWriter, v: Leaf[], by: Leaf): Leaf[] {
	return applied(p, BinaryOp.Mul, v, [p.held(by)]);
}

function overLength(p: CpuWriter, v: Leaf[]): Leaf[] {
	const parts = p.heldAll(v);
	return applied(p, BinaryOp.Div, parts, [p.held(lengthOf(p, parts))]);
}

// i - 2 * dot(n, i) * n, as WGSL has it.
function reflected(p: CpuWriter, i: Leaf[], n: Leaf[]): Leaf[] {
	const from = p.heldAll(i);
	const normal = p.heldAll(n);
	const twice = p.combined(
		BinaryOp.Mul,
		literalLeaf(ScalarKind.F32, 2.0),
		dotOf(p, normal, from),
	);
	return applied(p, BinaryOp.Sub, from, p.heldAll(scaled(p, normal, twice)));
}

function crossed(p: CpuWriter, left: Leaf[], right: Leaf[]): Leaf[] {
	const a = p.heldAll(left);
	const b = p.heldAll(right);
	return [0, 1, 2].map((i) => {
		const j = (i + 1) % 3;
		const k = (i + 2) % 3;
		return p.combined(
			BinaryOp.Sub,
			p.combined(BinaryOp.Mul, a[j], b[k]),
			p.combined(BinaryOp.Mul, a[k], b[j]),
		);
	});
}

function isZero(e: ShaderExpr): boolean {
	return e.kind == ExprKind.Literal && e.value == 0.0;
}

function loaded(p: CpuWriter, e: ShaderExpr): Leaf[] {
	const level = e.operands[e.operands.length - 1];
	if (e.operands.length > 4 || !isZero(level)) {
		return p.refused("a texel load from a level that is not 0");
	}
	const texture = resourceBinding(p, e.operands[0]);
	const place = p
		.heldAll(p.value(e.operands[1]))
		.map((leaf) => p.held(p.converted(leaf, ScalarKind.I32)));
	if (place.length != 2) {
		return p.refused("a texel load from a volume");
	}
	const layer =
		e.operands.length == 4
			? p.held(p.converted(p.value(e.operands[2])[0], ScalarKind.I32))
			: literalLeaf(ScalarKind.I32, 0.0);
	return p.loaded(texture, e.type.scalar, place[0], place[1], layer);
}

function sampledLevel(p: CpuWriter, e: ShaderExpr): Leaf[] {
	if (e.operands.length != 4 || !isZero(e.operands[3])) {
		return p.refused("a texture sample at a level that is not 0");
	}
	const uv = p.heldAll(p.value(e.operands[2]));
	const texture = resourceBinding(p, e.operands[0]);
	return p.sampled(texture, resourceBinding(p, e.operands[1]), uv[0], uv[1]);
}

export function intrinsicValue(p: CpuWriter, e: ShaderExpr): Leaf[] {
	if (e.intrinsic == Intrinsic.TextureSample) {
		return sampled(p, e);
	}
	if (e.intrinsic == Intrinsic.TextureLoad) {
		return loaded(p, e);
	}
	if (e.intrinsic == Intrinsic.TextureSampleLevel) {
		return sampledLevel(p, e);
	}
	if (e.intrinsic == Intrinsic.TextureDimensions) {
		const texture = resourceBinding(p, e.operands[0]);
		return ["widthOf", "heightOf"].map((name) => p.size(name, texture, e.type.scalar));
	}
	const args = e.operands.map((o) => p.value(o));
	const one = literalLeaf(ScalarKind.F32, 1.0);
	return match (e.intrinsic) {
		Intrinsic.Floor => math(p, "floor", args),
		Intrinsic.Sqrt => math(p, "sqrt", args),
		Intrinsic.Exp => math(p, "exp", args),
		Intrinsic.Pow => math(p, "pow", args),
		Intrinsic.Sin => math(p, "sin", args),
		Intrinsic.Cos => math(p, "cos", args),
		Intrinsic.Ceil => math(p, "ceil", args),
		Intrinsic.Trunc => math(p, "trunc", args),
		Intrinsic.Log => math(p, "log", args),
		Intrinsic.Log2 => math(p, "log2", args),
		Intrinsic.Tan => math(p, "tan", args),
		Intrinsic.Asin => math(p, "asin", args),
		Intrinsic.Acos => math(p, "acos", args),
		Intrinsic.Fract => args[0].map((x) => {
			const v = p.held(x);
			return p.combined(BinaryOp.Sub, v, p.math("floor", [v]));
		}),
		Intrinsic.Saturate => args[0].map((x) =>
			p.bounded(p.held(x), literalLeaf(ScalarKind.F32, 0.0), one),
		),
		Intrinsic.Normalize => overLength(p, args[0]),
		Intrinsic.Reflect => reflected(p, args[0], args[1]),
		Intrinsic.Transpose => {
			const from = e.operands[0].type;
			const m = p.heldAll(args[0]);
			const turned: Leaf[] = [];
			for (let row = 0; row < from.rows; row++) {
				for (let column = 0; column < from.columns; column++) {
					turned.push(m[column * from.rows + row]);
				}
			}
			turned;
		},
		Intrinsic.UpperLeft3x3 => {
			const m = p.heldAll(args[0]);
			[0, 1, 2, 4, 5, 6, 8, 9, 10].map((i) => m[i]);
		},
		Intrinsic.InverseSqrt => args[0].map((x) =>
			p.combined(BinaryOp.Div, one, p.math("sqrt", [x])),
		),
		Intrinsic.Cross => crossed(p, args[0], args[1]),
		Intrinsic.Distance => [lengthOf(p, applied(p, BinaryOp.Sub, args[0], args[1]))],
		Intrinsic.Atan2 => math(p, "atan2", args),
		Intrinsic.Abs => args[0].map((x) => p.absolute(x)),
		Intrinsic.Sign => args[0].map((x) => {
			const v = p.held(x);
			const zero = literalLeaf(v.scalar, 0.0);
			const below = p.chosen(
				p.combined(BinaryOp.Less, v, zero),
				literalLeaf(v.scalar, -1.0),
				zero,
			);
			return p.chosen(
				p.combined(BinaryOp.Greater, v, zero),
				literalLeaf(v.scalar, 1.0),
				below,
			);
		}),
		Intrinsic.Min => lanes(p, args, (a) => p.extreme(BinaryOp.Less, a[0], a[1])),
		Intrinsic.Max => lanes(p, args, (a) => p.extreme(BinaryOp.Greater, a[0], a[1])),
		Intrinsic.Clamp => lanes(p, args, (a) =>
			p.bounded(p.held(a[0]), p.held(a[1]), p.held(a[2])),
		),
		Intrinsic.Mix => lanes(p, args, (a) => {
			const t = p.held(a[2]);
			return p.combined(
				BinaryOp.Add,
				p.combined(BinaryOp.Mul, a[0], p.combined(BinaryOp.Sub, one, t)),
				p.combined(BinaryOp.Mul, a[1], t),
			);
		}),
		Intrinsic.Step => lanes(p, args, (a) =>
			p.chosen(p.combined(BinaryOp.Less, a[1], a[0]), literalLeaf(ScalarKind.F32, 0.0), one),
		),
		Intrinsic.Select => lanes(p, args, (a) => p.chosen(a[2], a[1], a[0])),
		Intrinsic.Dot => [dotOf(p, p.heldAll(args[0]), p.heldAll(args[1]))],
		Intrinsic.Length => [lengthOf(p, args[0])],
		Intrinsic.Dpdx => slope(p, "slopesX", args[0]),
		Intrinsic.Dpdy => slope(p, "slopesY", args[0]),
		Intrinsic.Fwidth => applied(
			p,
			BinaryOp.Add,
			slope(p, "slopesX", args[0]).map((leaf) => p.absolute(leaf)),
			slope(p, "slopesY", args[0]).map((leaf) => p.absolute(leaf)),
		),
		_ => p.refused(e.intrinsic.toString()),
	};
}
