import { Node, bindSym } from "std/meta";
import { BinaryOp, ScalarKind } from "../ir";
import { callNode, integerNode } from "../nodes";
import { CpuPrinter } from "./cpuPrinter";
import { isTest } from "./cpuWriter";
import {
	Leaf,
	computedLeaf,
	flagNode,
	floatNode,
	identifier,
	literalLeaf,
	literalNode,
	variableNode,
} from "./leaf";
import {
	NOTHING,
	rangeAbs,
	rangeAdd,
	rangeAtan2,
	rangeChosen,
	rangeClamp,
	rangeColor,
	rangeCos,
	rangeCount,
	rangeDepth,
	rangeDiv,
	rangeEqual,
	rangeExp,
	rangeFacing,
	rangeFloor,
	rangeLess,
	rangeLessEqual,
	rangeLoaded,
	rangeMax,
	rangeMayBeFalse,
	rangeMayBeTrue,
	rangeMin,
	rangeMul,
	rangeNegative,
	rangeNot,
	rangeOf,
	rangePixelX,
	rangePixelY,
	rangePow,
	rangeSin,
	rangeSqrt,
	rangeSquare,
	rangeSub,
	rangeTaken,
	rangeTexel,
	rangeUniform,
	rangeUnknown,
	rangeVarying,
	rangeWhole,
} from "./range";

// Writes a fragment stage over ranges (range.ms) in place of numbers: its function answers what the
// colour depends on over the rectangle whose varyings the stage holds. range.ms askArea
// runs it once for each way through the branches the rectangle leaves open.
export class AreaPrinter extends CpuPrinter {
	constructor(at: Node) {
		super(at);
	}

	made(scalar: ScalarKind, rule: Node | null, args: Node[]): Leaf {
		if (rule == null) {
			this.fail("a range rule that is not in scope");
			return literalLeaf(scalar, 0.0);
		}
		return computedLeaf(scalar, callNode(rule, args, this.at));
	}

	ruled(scalar: ScalarKind, rule: Node | null, args: Leaf[]): Leaf {
		return this.made(
			scalar,
			rule,
			args.map((leaf) => this.use(leaf)),
		);
	}

	use(leaf: Leaf): Node {
		if (leaf.name != "") {
			return identifier(leaf.name, this.at);
		}
		const node = leaf.node;
		return node == null
			? callNode(bindSym("rangeOf")!, [floatNode(leaf.value, this.at)], this.at)
			: node;
	}

	declareAs(name: string, leaf: Leaf, fixed: boolean): void {
		this.out.push(variableNode(name, "", this.use(leaf), fixed, this.at));
	}

	asks(rule: Node | null, test: Leaf): Node {
		return this.use(this.ruled(ScalarKind.Bool, rule, [test]));
	}

	branch(test: Leaf, yes: Node[], no: Node[]): void {
		const taken = callNode(
			bindSym("rangeTaken")!,
			[identifier("stage", this.at), this.use(test)],
			this.at,
		);
		this.fork(taken, yes, no);
	}

	either(test: Leaf, forYes: Node[], yes: Leaf[], forNo: Node[], no: Leaf[]): Leaf[] {
		const ifYes = yes.map((leaf) => this.variable(literalLeaf(leaf.scalar, 0.0)));
		const ifNo = no.map((leaf) => this.variable(literalLeaf(leaf.scalar, 0.0)));
		this.fork(this.asks(bindSym("rangeMayBeTrue"), test), this.settled(forYes, ifYes, yes), []);
		this.fork(this.asks(bindSym("rangeMayBeFalse"), test), this.settled(forNo, ifNo, no), []);
		return ifYes.map((leaf, i) => this.held(this.chosen(test, leaf, ifNo[i])));
	}

	whole(scalar: ScalarKind, value: Leaf): Leaf {
		const signed = flagNode(scalar == ScalarKind.I32, this.at);
		return this.made(scalar, bindSym("rangeWhole"), [this.use(value), signed]);
	}

	combined(op: BinaryOp, a: Leaf, b: Leaf): Leaf {
		const scalar = isTest(op) ? ScalarKind.Bool : a.scalar;
		const both = [a, b];
		const turned = [b, a];
		if (op == BinaryOp.Mul && a.name != "" && a.name == b.name) {
			return this.exact(this.ruled(scalar, bindSym("rangeSquare"), [a]));
		}
		return match (op) {
			BinaryOp.Add => this.exact(this.ruled(scalar, bindSym("rangeAdd"), both)),
			BinaryOp.Sub => this.exact(this.ruled(scalar, bindSym("rangeSub"), both)),
			BinaryOp.Mul => this.exact(this.ruled(scalar, bindSym("rangeMul"), both)),
			BinaryOp.Div => this.exact(this.ruled(scalar, bindSym("rangeDiv"), both)),
			BinaryOp.LogicalAnd => this.ruled(scalar, bindSym("rangeMin"), both),
			BinaryOp.LogicalOr => this.ruled(scalar, bindSym("rangeMax"), both),
			BinaryOp.Less => this.ruled(scalar, bindSym("rangeLess"), both),
			BinaryOp.LessEqual => this.ruled(scalar, bindSym("rangeLessEqual"), both),
			BinaryOp.Greater => this.ruled(scalar, bindSym("rangeLess"), turned),
			BinaryOp.GreaterEqual => this.ruled(scalar, bindSym("rangeLessEqual"), turned),
			BinaryOp.Equal => this.ruled(scalar, bindSym("rangeEqual"), both),
			BinaryOp.NotEqual => this.ruled(scalar, bindSym("rangeNot"), [
				this.ruled(scalar, bindSym("rangeEqual"), both),
			]),
			_ => this.ruled(scalar, bindSym("rangeUnknown"), both),
		};
	}

	// An integer's result, cut and bounded as an integer is.
	exact(value: Leaf): Leaf {
		return value.scalar == ScalarKind.F32 ? value : this.whole(value.scalar, value);
	}

	// Whether range.ms has no rule for a function, so its result is anything its operands reach.
	isLoose(name: string): boolean {
		return !["floor", "sqrt", "exp", "pow", "sin", "cos", "atan2"].includes(name);
	}

	math(name: string, args: Leaf[]): Leaf {
		const rule = match (name) {
			"floor" => bindSym("rangeFloor"),
			"sqrt" => bindSym("rangeSqrt"),
			"exp" => bindSym("rangeExp"),
			"pow" => bindSym("rangePow"),
			"sin" => bindSym("rangeSin"),
			"cos" => bindSym("rangeCos"),
			"atan2" => bindSym("rangeAtan2"),
			_ => bindSym("rangeUnknown"),
		};
		const given = args.length == 1 && this.isLoose(name) ? [args[0], args[0]] : args;
		return this.ruled(ScalarKind.F32, rule, given);
	}

	negated(a: Leaf): Leaf {
		return a.scalar == ScalarKind.Bool
			? this.ruled(a.scalar, bindSym("rangeNot"), [a])
			: this.exact(this.ruled(a.scalar, bindSym("rangeNegative"), [a]));
	}

	chosen(test: Leaf, yes: Leaf, no: Leaf): Leaf {
		return this.ruled(yes.scalar, bindSym("rangeChosen"), [test, yes, no]);
	}

	extreme(op: BinaryOp, a: Leaf, b: Leaf): Leaf {
		const rule = op == BinaryOp.Less ? bindSym("rangeMin") : bindSym("rangeMax");
		return this.ruled(a.scalar, rule, [a, b]);
	}

	absolute(a: Leaf): Leaf {
		return this.ruled(a.scalar, bindSym("rangeAbs"), [a]);
	}

	bounded(x: Leaf, low: Leaf, high: Leaf): Leaf {
		return this.ruled(x.scalar, bindSym("rangeClamp"), [x, low, high]);
	}

	converted(from: Leaf, to: ScalarKind): Leaf {
		if (from.scalar == to) {
			return from;
		}
		if (to == ScalarKind.Bool) {
			return this.combined(BinaryOp.NotEqual, from, literalLeaf(from.scalar, 0.0));
		}
		const node = this.use(from);
		return to == ScalarKind.F32 || from.scalar == ScalarKind.Bool
			? computedLeaf(to, node)
			: this.whole(to, computedLeaf(to, node));
	}

	stageRange(rule: Node | null, args: Node[]): Leaf {
		return this.made(ScalarKind.F32, rule, [identifier("stage", this.at)].concat(args));
	}

	varying(k: int32): Leaf {
		return this.stageRange(bindSym("rangeVarying"), [integerNode(k, this.at)]);
	}

	pixelPlace(): Leaf[] {
		const loose = this.held(this.stageRange(bindSym("rangeDepth"), []));
		return [
			this.stageRange(bindSym("rangePixelX"), []),
			this.stageRange(bindSym("rangePixelY"), []),
			loose,
			loose,
		];
	}

	frontFacing(): Leaf {
		const facing = this.stageRange(bindSym("rangeFacing"), []);
		return computedLeaf(ScalarKind.Bool, this.use(facing));
	}

	slope(field: string, k: int32): Leaf {
		return this.made(ScalarKind.F32, bindSym("rangeOf"), [this.stageElement(field, k)]);
	}

	uniform(at: int32, moved: Leaf | null): Leaf {
		if (moved == null) {
			return this.made(ScalarKind.F32, bindSym("rangeOf"), [
				this.stageElement("uniforms", at),
			]);
		}
		return this.stageRange(bindSym("rangeUniform"), [
			integerNode(at, this.at),
			this.use(moved),
		]);
	}

	fourOf(texel: Leaf): Leaf[] {
		const one = this.held(texel);
		return [one, one, one, one];
	}

	sampled(_texture: int32, _sampler: int32, u: Leaf, v: Leaf): Leaf[] {
		return this.fourOf(this.ruled(ScalarKind.F32, bindSym("rangeTexel"), [u, v]));
	}

	loose(from: Leaf[]): Leaf {
		let all = from[0];
		for (const leaf of from) {
			all = this.held(this.ruled(ScalarKind.F32, bindSym("rangeUnknown"), [all, leaf]));
		}
		return all;
	}

	sampledAt(_name: string, texture: int32, sampler: int32, place: Leaf[], amount: Leaf): Leaf[] {
		return place.length == 2 && amount.name == "" && amount.node == null
			? this.sampled(texture, sampler, place[0], place[1])
			: this.fourOf(this.loose(place.concat([amount])));
	}

	compared(_texture: int32, _sampler: int32, place: Leaf[], depth: Leaf): Leaf {
		return this.loose(place.concat([depth]));
	}

	loaded(_texture: int32, scalar: ScalarKind, place: Leaf[]): Leaf[] {
		const at = this.held(
			this.ruled(ScalarKind.F32, bindSym("rangeUnknown"), [place[0], place[1]]),
		);
		return this.fourOf(this.ruled(scalar, bindSym("rangeLoaded"), [at, place[2]]));
	}

	counted(name: string, resource: int32, level: Leaf[]): Leaf {
		if (level.some((leaf) => leaf.name != "" || leaf.node != null)) {
			return this.loose(level);
		}
		const args = [integerNode(resource, this.at)].concat(
			level.map((leaf) => literalNode(ScalarKind.I32, leaf.value, this.at)),
		);
		return this.made(ScalarKind.I32, bindSym("rangeCount"), [this.asked(name, args)]);
	}

	stored(_buffer: int32, scalar: ScalarKind, at: Leaf): Leaf {
		return this.ruled(scalar, bindSym("rangeUnknown"), [at, at]);
	}

	derived(_name: string, value: Leaf): Leaf {
		return this.loose([value]);
	}

	discard(): void {
		this.give(integerNode(NOTHING, this.at));
	}

	giveColor(color: Leaf[]): void {
		this.give(this.use(this.ruled(ScalarKind.I32, bindSym("rangeColor"), color)));
	}
}
