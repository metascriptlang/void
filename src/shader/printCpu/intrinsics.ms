import { Node, NodeKind, createNodeAt } from "std/meta";
import { BinaryOp, ExprKind, Intrinsic, ScalarKind, ShaderExpr, ShaderStage } from "../ir";
import { deviceBinding } from "../layout";
import { callNode, integerNode } from "../nodes";
import { applied, combined, dotOf, wide } from "./binary";
import { CpuWriter } from "./cpuWriter";
import {
	Leaf,
	binaryNode,
	chosenNode,
	computedLeaf,
	identifier,
	literalLeaf,
	mathNode,
	memberNode,
	unaryNode,
} from "./leaf";

function pick(p: CpuWriter, op: string, a: Leaf, b: Leaf): Leaf {
	const left = p.held(a);
	const right = p.held(b);
	return computedLeaf(
		a.scalar,
		chosenNode(
			binaryNode(op, p.use(left), p.use(right), p.at),
			p.use(left),
			p.use(right),
			p.at,
		),
	);
}

// x between low and high, and low when x is no number.
export function boundedNode(p: CpuWriter, x: Leaf, low: Leaf, high: Leaf): Node {
	return chosenNode(
		binaryNode(">", p.use(x), p.use(low), p.at),
		chosenNode(binaryNode("<", p.use(x), p.use(high), p.at), p.use(x), p.use(high), p.at),
		p.use(low),
		p.at,
	);
}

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
	return lanes(p, args, (a) =>
		computedLeaf(
			ScalarKind.F32,
			mathNode(
				name,
				a.map((leaf) => p.use(leaf)),
				p.at,
			),
		),
	);
}

function lengthOf(p: CpuWriter, v: Leaf[]): Leaf {
	const parts = p.heldAll(v);
	return computedLeaf(ScalarKind.F32, mathNode("sqrt", [p.use(dotOf(p, parts, parts))], p.at));
}

// Only a varying as it came from the vertex stage has a slope the rasteriser knows.
function slope(p: CpuWriter, field: string, v: Leaf[]): Leaf[] {
	return v.map((leaf) => {
		if (leaf.varying < 0) {
			p.fail("a derivative of what is no plain varying");
			return leaf;
		}
		return computedLeaf(ScalarKind.F32, p.stageElement(field, leaf.varying));
	});
}

function absolute(p: CpuWriter, x: Leaf): Leaf {
	const v = p.held(x);
	return computedLeaf(
		v.scalar,
		chosenNode(
			binaryNode("<", p.use(v), p.use(literalLeaf(v.scalar, 0.0)), p.at),
			unaryNode("-", p.use(v), p.at),
			p.use(v),
			p.at,
		),
	);
}

function resourceBinding(p: CpuWriter, e: ShaderExpr): Node {
	if (e.kind != ExprKind.Resource) {
		p.fail("a texture or sampler that is no binding");
		return integerNode(0, p.at);
	}
	const resource = p.module.resources[e.index];
	return integerNode(deviceBinding(resource), p.at);
}

function sampled(p: CpuWriter, e: ShaderExpr): Leaf[] {
	if (e.operands.length != 3 || p.stage != ShaderStage.Fragment) {
		return p.refused("a texture sample with an offset or outside a fragment");
	}
	const uv = p.heldAll(p.value(e.operands[2]));
	const call = callNode(
		memberNode(identifier("stage", p.at), "sample", p.at),
		[
			identifier("stage", p.at),
			resourceBinding(p, e.operands[0]),
			resourceBinding(p, e.operands[1]),
			p.use(uv[0]),
			p.use(uv[1]),
		],
		p.at,
	);
	p.out.push(createNodeAt(NodeKind.ExprStmt, { expr: call }, p.at.location));
	return [0, 1, 2, 3].map((i) =>
		p.held(computedLeaf(ScalarKind.F32, p.stageElement("texel", i as int32))),
	);
}

function sizeOf(p: CpuWriter, e: ShaderExpr): Leaf[] {
	return ["widthOf", "heightOf"].map((name) =>
		computedLeaf(
			e.type.scalar,
			callNode(
				memberNode(identifier("stage", p.at), name, p.at),
				[identifier("stage", p.at), resourceBinding(p, e.operands[0])],
				p.at,
			),
		),
	);
}

export function intrinsicValue(p: CpuWriter, e: ShaderExpr): Leaf[] {
	if (e.intrinsic == Intrinsic.TextureSample) {
		return sampled(p, e);
	}
	if (e.intrinsic == Intrinsic.TextureDimensions) {
		return sizeOf(p, e);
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
		Intrinsic.Atan2 => math(p, "atan2", args),
		Intrinsic.Abs => args[0].map((x) => absolute(p, x)),
		Intrinsic.Sign => args[0].map((x) => {
			const v = p.held(x);
			const zero = literalLeaf(v.scalar, 0.0);
			return computedLeaf(
				v.scalar,
				chosenNode(
					binaryNode(">", p.use(v), p.use(zero), p.at),
					p.use(literalLeaf(v.scalar, 1.0)),
					chosenNode(
						binaryNode("<", p.use(v), p.use(zero), p.at),
						p.use(literalLeaf(v.scalar, -1.0)),
						p.use(zero),
						p.at,
					),
					p.at,
				),
			);
		}),
		Intrinsic.Min => lanes(p, args, (a) => pick(p, "<", a[0], a[1])),
		Intrinsic.Max => lanes(p, args, (a) => pick(p, ">", a[0], a[1])),
		Intrinsic.Clamp => lanes(p, args, (a) =>
			computedLeaf(a[0].scalar, boundedNode(p, p.held(a[0]), p.held(a[1]), p.held(a[2]))),
		),
		Intrinsic.Mix => lanes(p, args, (a) => {
			const t = p.held(a[2]);
			return combined(
				p,
				BinaryOp.Add,
				combined(p, BinaryOp.Mul, a[0], combined(p, BinaryOp.Sub, one, t)),
				combined(p, BinaryOp.Mul, a[1], t),
			);
		}),
		Intrinsic.Step => lanes(p, args, (a) =>
			computedLeaf(
				ScalarKind.F32,
				chosenNode(
					binaryNode("<", p.use(a[1]), p.use(a[0]), p.at),
					p.use(literalLeaf(ScalarKind.F32, 0.0)),
					p.use(one),
					p.at,
				),
			),
		),
		Intrinsic.Select => lanes(p, args, (a) =>
			computedLeaf(a[0].scalar, chosenNode(p.use(a[2]), p.use(a[1]), p.use(a[0]), p.at)),
		),
		Intrinsic.Dot => [dotOf(p, p.heldAll(args[0]), p.heldAll(args[1]))],
		Intrinsic.Length => [lengthOf(p, args[0])],
		Intrinsic.Dpdx => slope(p, "slopesX", args[0]),
		Intrinsic.Dpdy => slope(p, "slopesY", args[0]),
		Intrinsic.Fwidth => applied(
			p,
			BinaryOp.Add,
			slope(p, "slopesX", args[0]).map((leaf) => absolute(p, leaf)),
			slope(p, "slopesY", args[0]).map((leaf) => absolute(p, leaf)),
		),
		_ => p.refused(e.intrinsic.toString()),
	};
}
