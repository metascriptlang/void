import { Node } from "std/meta";
import { ExprKind, ScalarKind, ShaderExpr, ShaderTypeKind, UnaryOp } from "../ir";
import { integerNode } from "../nodes";
import { binaryValue, wide } from "./binary";
import { CpuWriter } from "./cpuWriter";
import { boundedNode, intrinsicValue } from "./intrinsics";
import {
	Leaf,
	binaryNode,
	castNode,
	chosenNode,
	computedLeaf,
	elementNode,
	identifier,
	leafScalars,
	literalLeaf,
	memberLeaf,
	memberNode,
	unaryNode,
} from "./leaf";

const INT32_LAST_FLOAT = 2147483520.0;
const UINT32_LAST_FLOAT = 4294967040.0;

// GLSL and WGSL leave a float past the integer's range undefined or saturate it; MetaScript traps.
function converted(p: CpuWriter, from: Leaf, to: ScalarKind): Leaf {
	if (from.scalar == to) {
		return from;
	}
	if (from.scalar == ScalarKind.Bool) {
		return computedLeaf(
			to,
			chosenNode(p.use(from), p.use(literalLeaf(to, 1.0)), p.use(literalLeaf(to, 0.0)), p.at),
		);
	}
	if (to == ScalarKind.Bool) {
		return computedLeaf(
			to,
			binaryNode("!=", p.use(from), p.use(literalLeaf(from.scalar, 0.0)), p.at),
		);
	}
	if (from.scalar == ScalarKind.F32) {
		const signed = to == ScalarKind.I32;
		const whole = p.held(from);
		return computedLeaf(
			to,
			castNode(
				to,
				boundedNode(
					p,
					whole,
					literalLeaf(ScalarKind.F32, signed ? -2147483648.0 : 0.0),
					literalLeaf(ScalarKind.F32, signed ? INT32_LAST_FLOAT : UINT32_LAST_FLOAT),
				),
				p.at,
			),
		);
	}
	return computedLeaf(to, castNode(to, p.use(from), p.at));
}

function constructed(p: CpuWriter, e: ShaderExpr): Leaf[] {
	const wanted = leafScalars(p.module, e.type);
	const given: Leaf[] = [];
	for (const o of e.operands) {
		for (const leaf of p.value(o)) {
			given.push(leaf);
		}
	}
	if (e.type.kind == ShaderTypeKind.Matrix && given.length != wanted.length) {
		return p.refused("a matrix made from " + String(given.length) + " scalars");
	}
	const parts = given.length == 1 && wanted.length > 1 ? [p.held(given[0])] : given;
	return wanted.map((scalar, i) => {
		const part = wide(parts, i as int32);
		return e.type.kind == ShaderTypeKind.Struct ? part : converted(p, part, scalar);
	});
}

function picked(p: CpuWriter, e: ShaderExpr): Leaf[] {
	const test = p.held(p.value(e.operands[0])[0]);
	let yes: Leaf[] = [];
	let no: Leaf[] = [];
	const forYes = p.within(() => {
		yes = p.value(e.operands[1]);
	});
	const forNo = p.within(() => {
		no = p.value(e.operands[2]);
	});
	if (forYes.length == 0 && forNo.length == 0) {
		return yes.map((leaf, i) =>
			computedLeaf(leaf.scalar, chosenNode(p.use(test), p.use(leaf), p.use(no[i]), p.at)),
		);
	}
	const result = yes.map((leaf) => p.variable(literalLeaf(leaf.scalar, 0.0)));
	const settled = (steps: Node[], value: Leaf[]): Node[] => {
		return p.within(() => {
			for (const step of steps) {
				p.out.push(step);
			}
			for (let i = 0; i < value.length; i++) {
				p.store(result[i], value[i]);
			}
		});
	};
	p.branch(p.use(test), settled(forYes, yes), settled(forNo, no));
	return result;
}

function blockMember(p: CpuWriter, e: ShaderExpr, moved: Leaf | null): Leaf[] {
	const first = p.blocks[e.index].first + p.blocks[e.index].members[e.member].offset;
	const element = e.type.kind == ShaderTypeKind.Array ? e.type.element[0] : e.type;
	const row = element.rows == 2 ? 2 : 4;
	const out: Leaf[] = [];
	const scalars = leafScalars(p.module, moved == null ? e.type : element);
	for (let i = 0; i < scalars.length; i++) {
		const tight = element.kind != ShaderTypeKind.Matrix || element.rows != 3;
		const at = first + (tight ? i : (i / element.rows) * row + (i % element.rows));
		const uniforms = memberNode(identifier("stage", p.at), "uniforms", p.at);
		const place =
			moved == null
				? integerNode(at, p.at)
				: binaryNode("+", integerNode(at, p.at), p.use(moved), p.at);
		out.push(computedLeaf(ScalarKind.F32, elementNode(uniforms, place, p.at)));
	}
	return out;
}

function indexed(p: CpuWriter, e: ShaderExpr): Leaf[] {
	const from = e.operands[0];
	const size = leafScalars(p.module, e.type).length;
	const by = e.operands[1];
	if (by.kind == ExprKind.Literal) {
		const first = (by.value as int32) * size;
		return p.value(from).slice(first, first + size);
	}
	const index = p.held(converted(p, p.value(by)[0], ScalarKind.I32));
	if (from.kind == ExprKind.BlockMember) {
		const step = literalLeaf(ScalarKind.I32, size as float64);
		return blockMember(
			p,
			from,
			p.held(computedLeaf(ScalarKind.I32, binaryNode("*", p.use(index), p.use(step), p.at))),
		);
	}
	const all = p.heldAll(p.value(from));
	const out: Leaf[] = [];
	for (let lane = 0; lane < size; lane++) {
		let chosen = all[all.length - size + lane];
		for (let i = all.length / size - 2; i >= 0; i--) {
			const test = binaryNode(
				"==",
				p.use(index),
				p.use(literalLeaf(ScalarKind.I32, i as float64)),
				p.at,
			);
			chosen = computedLeaf(
				chosen.scalar,
				chosenNode(test, p.use(all[i * size + lane]), p.use(chosen), p.at),
			);
		}
		out.push(chosen);
	}
	return out;
}

export function valueOf(p: CpuWriter, e: ShaderExpr): Leaf[] {
	return match (e.kind) {
		ExprKind.Literal => leafScalars(p.module, e.type).map((s) => literalLeaf(s, e.value)),
		ExprKind.Local => p.frame.locals[e.index],
		ExprKind.Param => p.frame.params[e.index],
		ExprKind.Constant => p.value(p.module.constants[e.index].value),
		ExprKind.Io => p.ios[e.index],
		ExprKind.BlockMember => blockMember(p, e, null),
		ExprKind.Unary => p
			.value(e.operands[0])
			.map((leaf) =>
				computedLeaf(
					leaf.scalar,
					unaryNode(e.unary == UnaryOp.Not ? "!" : "-", p.use(leaf), p.at),
				),
			),
		ExprKind.Binary => binaryValue(p, e),
		ExprKind.Conditional => picked(p, e),
		ExprKind.Call => p.call(
			p.module.functions[e.index],
			e.operands.map((o) => p.value(o)),
		),
		ExprKind.Intrinsic => intrinsicValue(p, e),
		ExprKind.Construct => constructed(p, e),
		ExprKind.Convert => p.value(e.operands[0]).map((leaf) => converted(p, leaf, e.type.scalar)),
		ExprKind.Field => {
			const first = memberLeaf(p.module, e.operands[0].type, e.index);
			p.value(e.operands[0]).slice(first, first + leafScalars(p.module, e.type).length);
		},
		ExprKind.Swizzle => {
			const whole = p.heldAll(p.value(e.operands[0]));
			e.components.map((c) => whole[c]);
		},
		ExprKind.Index => indexed(p, e),
		ExprKind.Resource | ExprKind.Workgroup | ExprKind.Private => p.refused(
			"a " + e.kind.toString() + " read as a value",
		),
	};
}
