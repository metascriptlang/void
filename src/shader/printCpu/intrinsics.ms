import {
	BinaryOp,
	ExprKind,
	Intrinsic,
	ScalarKind,
	ShaderExpr,
	ShaderStage,
	ShaderTypeKind,
	TextureShape,
	isArrayTexture,
} from "../ir";
import { deviceBinding } from "../layout";
import { applied, dotOf, wide } from "./binary";
import { isMath, mathName } from "../spelling/intrinsic";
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

// The rasteriser knows the slope of a varying as it came from the vertex stage; any other value is
// asked of the quad's other pixels.
function slope(p: CpuWriter, right: boolean, v: Leaf[]): Leaf[] {
	return p
		.heldAll(v)
		.map((leaf) =>
			leaf.varying >= 0
				? p.slope(right ? "slopesX" : "slopesY", leaf.varying)
				: p.derived(right ? "slopeX" : "slopeY", leaf),
		);
}

function resourceBinding(p: CpuWriter, e: ShaderExpr): int32 {
	if (e.kind != ExprKind.Resource) {
		p.fail("a texture or sampler that is no binding");
		return 0;
	}
	return deviceBinding(p.module.resources[e.index]);
}

// A sample's operands: texture, sampler, coordinates, the layer of an array, and `rest` more.
function placeOf(p: CpuWriter, e: ShaderExpr, rest: int32): Leaf[] {
	const layered = isArrayTexture(e.operands[0].type);
	if (e.operands.length != 3 + (layered ? 1 : 0) + rest) {
		return p.refused("a texture sample with an offset");
	}
	const place = p.value(e.operands[2]);
	if (layered) {
		if (place.length == 3) {
			return p.refused("a texture sample of an array of cubes");
		}
		const layer = p.converted(p.value(e.operands[3])[0], ScalarKind.F32);
		return p.heldAll(place.concat([literalLeaf(ScalarKind.F32, 0.0), layer]));
	}
	return p.heldAll(place);
}

function sampled(p: CpuWriter, e: ShaderExpr): Leaf[] {
	const biased = e.intrinsic == Intrinsic.TextureSampleBias;
	if (p.stage != ShaderStage.Fragment) {
		return p.refused("a texture sample without a level outside a fragment");
	}
	const place = placeOf(p, e, biased ? 1 : 0);
	const texture = resourceBinding(p, e.operands[0]);
	const sampler = resourceBinding(p, e.operands[1]);
	if (!biased && place.length == 2) {
		return p.sampled(texture, sampler, place[0], place[1]);
	}
	const bias = biased
		? p.value(e.operands[e.operands.length - 1])[0]
		: literalLeaf(ScalarKind.F32, 0.0);
	return p.sampledAt("sampleBias", texture, sampler, place, bias);
}

function sampledLevel(p: CpuWriter, e: ShaderExpr): Leaf[] {
	const place = placeOf(p, e, 1);
	const level = p.converted(p.value(e.operands[e.operands.length - 1])[0], ScalarKind.F32);
	const texture = resourceBinding(p, e.operands[0]);
	return p.sampledAt("sampleLevel", texture, resourceBinding(p, e.operands[1]), place, level);
}

function compared(p: CpuWriter, e: ShaderExpr): Leaf[] {
	const place = placeOf(p, e, 1);
	const depth = p.value(e.operands[e.operands.length - 1])[0];
	const texture = resourceBinding(p, e.operands[0]);
	return [p.compared(texture, resourceBinding(p, e.operands[1]), place, depth)];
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

// As src/shader/std/vectorAlgebra.ms computes it: nothing where the ray is reflected whole.
function refracted(p: CpuWriter, i: Leaf[], n: Leaf[], ratio: Leaf): Leaf[] {
	const zero = literalLeaf(ScalarKind.F32, 0.0);
	const one = literalLeaf(ScalarKind.F32, 1.0);
	const from = p.heldAll(i);
	const normal = p.heldAll(n);
	const eta = p.held(ratio);
	const cosine = p.held(dotOf(p, normal, from));
	const sine2 = p.combined(BinaryOp.Sub, one, p.combined(BinaryOp.Mul, cosine, cosine));
	const bent = p.combined(BinaryOp.Mul, p.combined(BinaryOp.Mul, eta, eta), sine2);
	const k = p.held(p.combined(BinaryOp.Sub, one, bent));
	const root = p.math("sqrt", [p.extreme(BinaryOp.Greater, k, zero)]);
	const along = p.held(p.combined(BinaryOp.Add, p.combined(BinaryOp.Mul, eta, cosine), root));
	const passes = p.held(p.combined(BinaryOp.GreaterEqual, k, zero));
	return from.map((x, c) => {
		const turned = p.combined(BinaryOp.Mul, along, normal[c]);
		const ray = p.combined(BinaryOp.Sub, p.combined(BinaryOp.Mul, eta, x), turned);
		return p.held(p.chosen(passes, ray, zero));
	});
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

function wholes(p: CpuWriter, e: ShaderExpr): Leaf[] {
	return p.value(e).map((leaf) => p.held(p.converted(leaf, ScalarKind.I32)));
}

function loaded(p: CpuWriter, e: ShaderExpr): Leaf[] {
	const layered = isArrayTexture(e.operands[0].type);
	const at = wholes(p, e.operands[1]);
	if (at.length != 2 || e.operands[0].type.shape == TextureShape.Multisampled2d) {
		return p.refused("a texel load from a volume or a multisampled texture");
	}
	const layer = layered ? wholes(p, e.operands[2])[0] : literalLeaf(ScalarKind.I32, 0.0);
	const level = wholes(p, e.operands[layered ? 3 : 2])[0];
	const texture = resourceBinding(p, e.operands[0]);
	const texel = p.loaded(texture, e.type.scalar, [at[0], at[1], layer, level]);
	return texel.slice(0, e.type.rows);
}

function counted(p: CpuWriter, e: ShaderExpr): Leaf[] {
	const from = e.operands[0];
	const resource = resourceBinding(p, from);
	const as = (count: Leaf): Leaf => p.converted(count, e.type.scalar);
	if (e.intrinsic == Intrinsic.ArrayLength) {
		const stride = p.elementBytes(from.index) / 4;
		const words = p.counted("wordsOf", resource, []);
		return [
			as(p.combined(BinaryOp.Div, words, literalLeaf(ScalarKind.I32, stride as float64))),
		];
	}
	if (e.intrinsic != Intrinsic.TextureDimensions) {
		const name = e.intrinsic == Intrinsic.TextureNumLayers ? "layersOf" : "levelsOf";
		return [as(p.counted(name, resource, []))];
	}
	const levels = e.operands.slice(1).filter((o) => o.type.kind != ShaderTypeKind.Sampler);
	const level = levels.length > 0 ? wholes(p, levels[0]) : [literalLeaf(ScalarKind.I32, 0.0)];
	return ["widthOf", "heightOf"].map((name) => as(p.counted(name, resource, level)));
}

// The nearest whole number, the even one of two as near.
function rounded(p: CpuWriter, x: Leaf): Leaf {
	const half = literalLeaf(ScalarKind.F32, 0.5);
	const one = literalLeaf(ScalarKind.F32, 1.0);
	const v = p.held(x);
	const under = p.held(p.math("floor", [v]));
	const over = p.held(p.combined(BinaryOp.Add, under, one));
	const part = p.held(p.combined(BinaryOp.Sub, v, under));
	const halves = p.math("floor", [p.combined(BinaryOp.Mul, under, half)]);
	const isEven = p.combined(
		BinaryOp.Equal,
		p.combined(BinaryOp.Mul, halves, literalLeaf(ScalarKind.F32, 2.0)),
		under,
	);
	const middle = p.held(p.chosen(p.held(isEven), under, over));
	const above = p.held(p.chosen(p.combined(BinaryOp.Greater, part, half), over, middle));
	return p.chosen(p.combined(BinaryOp.Less, part, half), under, above);
}

// The determinant of the 2x2 or 3x3 matrix whose columns are `m`, one after another.
function determinantOf(p: CpuWriter, m: Leaf[]): Leaf[] {
	const less = (a: Leaf, b: Leaf, c: Leaf, d: Leaf): Leaf =>
		p.combined(BinaryOp.Sub, p.combined(BinaryOp.Mul, a, b), p.combined(BinaryOp.Mul, c, d));
	if (m.length == 4) {
		return [less(m[0], m[3], m[2], m[1])];
	}
	if (m.length != 9) {
		return p.refused("the determinant of a matrix that is not 2x2 or 3x3");
	}
	const across = p.heldAll(crossed(p, m.slice(3, 6), m.slice(6, 9)));
	return [dotOf(p, m.slice(0, 3), across)];
}

// Each product and its sign: + where `signs` has one.
function summed(p: CpuWriter, signs: string, products: Leaf[][]): Leaf {
	const zero = literalLeaf(ScalarKind.F32, 0.0);
	let sum = zero;
	for (let i = 0; i < products.length; i++) {
		const product = p.combined(BinaryOp.Mul, products[i][0], products[i][1]);
		const op = signs.charAt(i) == "+" ? BinaryOp.Add : BinaryOp.Sub;
		sum = i == 0 && op == BinaryOp.Add ? product : p.combined(op, sum, product);
	}
	return p.held(sum);
}

// The inverse of a 4x4 matrix by its 2x2 minors.
function inverted(p: CpuWriter, m: Leaf[]): Leaf[] {
	if (m.length != 16) {
		return p.refused("the inverse of a matrix that is not 4x4");
	}
	const at = (row: int32, column: int32): Leaf => m[row * 4 + column];
	const pairs = [[0, 1], [0, 2], [0, 3], [1, 2], [1, 3], [2, 3]];
	const minors = (row: int32): Leaf[] =>
		pairs.map(([a, b]) =>
			summed(p, "+-", [[at(row, a), at(row + 1, b)], [at(row + 1, a), at(row, b)]]),
		);
	const s = minors(0);
	const c = minors(2);
	const whole = summed(
		p,
		"+-++-+",
		[0, 1, 2, 3, 4, 5].map((i) => [s[i], c[5 - i]]),
	);
	// The minors of the two columns a cofactor leaves out of its three.
	const kept = [[5, 4, 3], [5, 2, 1], [4, 2, 0], [3, 1, 0]];
	const others = [[1, 2, 3], [0, 2, 3], [0, 1, 3], [0, 1, 2]];
	const from = [1, 0, 3, 2];
	const out: Leaf[] = [];
	for (let row = 0; row < 4; row++) {
		for (let column = 0; column < 4; column++) {
			const minor = column < 2 ? c : s;
			const products = [0, 1, 2].map((k) => [
				at(from[column], others[row][k]),
				minor[kept[row][k]],
			]);
			const signs = (row + column) % 2 == 0 ? "+-+" : "-+-";
			out.push(p.held(p.combined(BinaryOp.Div, summed(p, signs, products), whole)));
		}
	}
	return out;
}

// t * t * (3 - 2 * t) of how far x lies from low to high.
function eased(p: CpuWriter, low: Leaf, high: Leaf, x: Leaf): Leaf {
	const from = p.held(low);
	const all = p.combined(BinaryOp.Sub, high, from);
	const share = p.held(p.combined(BinaryOp.Div, p.combined(BinaryOp.Sub, x, from), p.held(all)));
	const t = p.held(
		p.bounded(share, literalLeaf(ScalarKind.F32, 0.0), literalLeaf(ScalarKind.F32, 1.0)),
	);
	const bend = p.combined(
		BinaryOp.Sub,
		literalLeaf(ScalarKind.F32, 3.0),
		p.combined(BinaryOp.Mul, literalLeaf(ScalarKind.F32, 2.0), t),
	);
	return p.combined(BinaryOp.Mul, p.combined(BinaryOp.Mul, t, t), p.held(bend));
}

function compareLanes(p: CpuWriter, op: BinaryOp, args: Leaf[][]): Leaf[] {
	return lanes(p, args, (a) => p.combined(op, a[0], a[1]));
}

function joinedTests(p: CpuWriter, op: BinaryOp, tests: Leaf[]): Leaf {
	const held = p.heldAll(tests);
	return held.slice(1).reduce((all, test) => p.combined(op, all, test), held[0]);
}

function refusedName(op: Intrinsic): string {
	return match (op) {
		Intrinsic.DpdxFine => "dpdxFine",
		Intrinsic.DpdyFine => "dpdyFine",
		Intrinsic.FwidthFine => "fwidthFine",
		Intrinsic.TextureSampleGrad => "textureSampleGrad",
		Intrinsic.TextureSampleCompare => "textureSampleCompare: textureSampleCompareLevel is one it can",
		Intrinsic.TextureNumSamples => "textureNumSamples",
		Intrinsic.TextureStore => "textureStore",
		_ => isMath(op) ? mathName(op) : "an integer, atomic or compute function",
	};
}

function isCount(op: Intrinsic): boolean {
	return (
		op == Intrinsic.TextureDimensions ||
		op == Intrinsic.TextureNumLayers ||
		op == Intrinsic.TextureNumLevels ||
		op == Intrinsic.ArrayLength
	);
}

export function intrinsicValue(p: CpuWriter, e: ShaderExpr): Leaf[] {
	if (e.intrinsic == Intrinsic.TextureSample || e.intrinsic == Intrinsic.TextureSampleBias) {
		return sampled(p, e);
	}
	if (e.intrinsic == Intrinsic.TextureSampleCompareLevel) {
		return compared(p, e);
	}
	if (e.intrinsic == Intrinsic.TextureLoad) {
		return loaded(p, e);
	}
	if (e.intrinsic == Intrinsic.TextureSampleLevel) {
		return sampledLevel(p, e);
	}
	if (isCount(e.intrinsic)) {
		return counted(p, e);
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
		Intrinsic.Exp2 => args[0].map((x) => p.math("pow", [literalLeaf(ScalarKind.F32, 2.0), x])),
		Intrinsic.Round => args[0].map((x) => rounded(p, x)),
		Intrinsic.Smoothstep => lanes(p, args, (a) => eased(p, a[0], a[1], a[2])),
		Intrinsic.Determinant => determinantOf(p, p.heldAll(args[0])),
		Intrinsic.Inverse => inverted(p, p.heldAll(args[0])),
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
		Intrinsic.Refract => refracted(p, args[0], args[1], args[2][0]),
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
		Intrinsic.Atan => math(p, "atan", args),
		Intrinsic.Sinh => math(p, "sinh", args),
		Intrinsic.Cosh => math(p, "cosh", args),
		Intrinsic.Tanh => math(p, "tanh", args),
		Intrinsic.Asinh => math(p, "asinh", args),
		Intrinsic.Acosh => math(p, "acosh", args),
		Intrinsic.Atanh => math(p, "atanh", args),
		Intrinsic.Degrees => scaled(p, args[0], literalLeaf(ScalarKind.F32, 180.0 / Math.PI)),
		Intrinsic.Radians => scaled(p, args[0], literalLeaf(ScalarKind.F32, Math.PI / 180.0)),
		Intrinsic.Fma => lanes(p, args, (a) =>
			p.combined(BinaryOp.Add, p.combined(BinaryOp.Mul, a[0], a[1]), a[2]),
		),
		Intrinsic.FaceForward => {
			const facing = dotOf(p, p.heldAll(args[1]), p.heldAll(args[2]));
			const kept = p.held(
				p.combined(BinaryOp.Less, facing, literalLeaf(ScalarKind.F32, 0.0)),
			);
			p.heldAll(args[0]).map((x) => p.chosen(kept, x, p.negated(x)));
		},
		Intrinsic.LessThan => compareLanes(p, BinaryOp.Less, args),
		Intrinsic.LessThanEqual => compareLanes(p, BinaryOp.LessEqual, args),
		Intrinsic.GreaterThan => compareLanes(p, BinaryOp.Greater, args),
		Intrinsic.GreaterThanEqual => compareLanes(p, BinaryOp.GreaterEqual, args),
		Intrinsic.Equal => compareLanes(p, BinaryOp.Equal, args),
		Intrinsic.NotEqual => compareLanes(p, BinaryOp.NotEqual, args),
		Intrinsic.Any => [joinedTests(p, BinaryOp.LogicalOr, args[0])],
		Intrinsic.All => [joinedTests(p, BinaryOp.LogicalAnd, args[0])],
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
		Intrinsic.Dpdx | Intrinsic.DpdxCoarse => slope(p, true, args[0]),
		Intrinsic.Dpdy | Intrinsic.DpdyCoarse => slope(p, false, args[0]),
		Intrinsic.Fwidth | Intrinsic.FwidthCoarse => applied(
			p,
			BinaryOp.Add,
			slope(p, true, args[0]).map((leaf) => p.absolute(leaf)),
			slope(p, false, args[0]).map((leaf) => p.absolute(leaf)),
		),
		_ => p.refused(refusedName(e.intrinsic)),
	};
}
