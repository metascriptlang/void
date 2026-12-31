import { Node } from "std/meta";
import { BinaryOp, ScalarKind, ShaderExpr, ShaderFunction, ShaderModule, ShaderStage } from "../ir";
import { BlockMember } from "../blockMember";
import { callNode, integerNode } from "../nodes";
import { binaryOperator } from "../spelling";
import {
	Leaf,
	binaryNode,
	breakNode,
	castNode,
	chosenNode,
	computedLeaf,
	elementNode,
	identifier,
	ifNode,
	literalLeaf,
	literalNode,
	loopNode,
	mathNode,
	memberNode,
	namedLeaf,
	returnNode,
	stepNode,
	typeText,
	unaryNode,
	variableNode,
} from "./leaf";

export class UniformBlock {
	first: int32 = 0;
	floats: int32 = 0;
	members: BlockMember[] = [];
}

export class Frame {
	params: Leaf[][] = [];
	locals: Leaf[][] = [];
	writtenLocals: int32[] = [];
	result: Leaf[] = [];
	label: string = "";
	breaks: string[] = [];
	continues: string[] = [];
}

const INT32_LAST_FLOAT = 2147483520.0;
const UINT32_LAST_FLOAT = 4294967040.0;

export function isTest(op: BinaryOp): boolean {
	return (
		op == BinaryOp.Equal ||
		op == BinaryOp.NotEqual ||
		op == BinaryOp.Less ||
		op == BinaryOp.LessEqual ||
		op == BinaryOp.Greater ||
		op == BinaryOp.GreaterEqual
	);
}

// The function being written: its statements so far and the variables that hold each value.
export abstract class CpuWriter {
	module: ShaderModule = new ShaderModule();
	stage: ShaderStage = ShaderStage.Vertex;
	blocks: UniformBlock[] = [];
	at: Node;
	error: string = "";
	out: Node[] = [];
	ios: Leaf[][] = [];
	frame: Frame = new Frame();
	names: int32 = 0;

	constructor(at: Node) {
		this.at = at;
	}

	abstract value(e: ShaderExpr): Leaf[];
	abstract picked(e: ShaderExpr): Leaf[];
	abstract call(f: ShaderFunction, args: Leaf[][]): Leaf[];

	fail(message: string): void {
		if (this.error == "") {
			this.error = message;
		}
	}

	refused(message: string): Leaf[] {
		this.fail(message);
		// As many scalars as the widest value has, so what reads the refused one goes on to the end.
		const none: Leaf[] = [];
		for (let i = 0; i < 16; i++) {
			none.push(literalLeaf(ScalarKind.F32, 0.0));
		}
		return none;
	}

	newName(prefix: string): string {
		this.names += 1;
		return prefix + String(this.names);
	}

	use(leaf: Leaf): Node {
		if (leaf.name != "") {
			return identifier(leaf.name, this.at);
		}
		const node = leaf.node;
		return node == null ? literalNode(leaf.scalar, leaf.value, this.at) : node;
	}

	declareAs(name: string, leaf: Leaf, fixed: boolean): void {
		const type = typeText(leaf.scalar);
		this.out.push(variableNode(name, type, this.use(leaf), fixed, this.at));
	}

	// A leaf that may be read more than once: an expression is stored in a constant first.
	held(leaf: Leaf): Leaf {
		if (leaf.node == null) {
			return leaf;
		}
		const name = this.newName("t");
		this.declareAs(name, leaf, true);
		return namedLeaf(leaf.scalar, name, true);
	}

	heldAll(leaves: Leaf[]): Leaf[] {
		return leaves.map((leaf) => this.held(leaf));
	}

	variable(value: Leaf): Leaf {
		const name = this.newName("v");
		this.declareAs(name, value, false);
		return namedLeaf(value.scalar, name, false);
	}

	store(to: Leaf, value: Leaf): void {
		const stored = binaryNode("=", identifier(to.name, this.at), this.use(value), this.at);
		this.out.push(stepNode(stored, this.at));
	}

	stageElement(field: string, index: int32): Node {
		return elementNode(
			memberNode(identifier("stage", this.at), field, this.at),
			integerNode(index, this.at),
			this.at,
		);
	}

	storeStage(field: string, index: int32, value: Leaf): void {
		const place = this.stageElement(field, index);
		this.out.push(stepNode(binaryNode("=", place, this.use(value), this.at), this.at));
	}

	within(write: () => void): Node[] {
		const outer = this.out;
		this.out = [];
		write();
		const inner = this.out;
		this.out = outer;
		return inner;
	}

	branch(test: Leaf, yes: Node[], no: Node[]): void {
		this.fork(this.use(test), yes, no);
	}

	fork(condition: Node, yes: Node[], no: Node[]): void {
		this.out.push(ifNode(condition, yes, no, this.at));
	}

	leave(label: string): void {
		this.out.push(breakNode(label, this.at));
	}

	loop(label: string, body: Node[], again: boolean): void {
		this.out.push(loopNode(label, body, again, this.at));
	}

	// What a pixel computes, one scalar at a time. areaPrinter.ms gives each its meaning over a
	// rectangle.
	combined(op: BinaryOp, a: Leaf, b: Leaf): Leaf {
		return computedLeaf(
			isTest(op) ? ScalarKind.Bool : a.scalar,
			binaryNode(binaryOperator(op), this.use(a), this.use(b), this.at),
		);
	}

	math(name: string, args: Leaf[]): Leaf {
		const given = args.map((leaf) => this.use(leaf));
		return computedLeaf(ScalarKind.F32, mathNode(name, given, this.at));
	}

	negated(a: Leaf): Leaf {
		const operator = a.scalar == ScalarKind.Bool ? "!" : "-";
		return computedLeaf(a.scalar, unaryNode(operator, this.use(a), this.at));
	}

	chosen(test: Leaf, yes: Leaf, no: Leaf): Leaf {
		return computedLeaf(
			yes.scalar,
			chosenNode(this.use(test), this.use(yes), this.use(no), this.at),
		);
	}

	extreme(op: BinaryOp, a: Leaf, b: Leaf): Leaf {
		const left = this.held(a);
		const right = this.held(b);
		return this.chosen(this.combined(op, left, right), left, right);
	}

	absolute(a: Leaf): Leaf {
		const v = this.held(a);
		const below = this.combined(BinaryOp.Less, v, literalLeaf(v.scalar, 0.0));
		return this.chosen(below, this.negated(v), v);
	}

	// x between low and high, and low when x is no number.
	bounded(x: Leaf, low: Leaf, high: Leaf): Leaf {
		const under = this.chosen(this.combined(BinaryOp.Less, x, high), x, high);
		return this.chosen(this.combined(BinaryOp.Greater, x, low), under, low);
	}

	// GLSL and WGSL leave a float past the integer's range undefined or saturate it; MetaScript traps.
	converted(from: Leaf, to: ScalarKind): Leaf {
		if (from.scalar == to) {
			return from;
		}
		if (from.scalar == ScalarKind.Bool) {
			return this.chosen(from, literalLeaf(to, 1.0), literalLeaf(to, 0.0));
		}
		if (to == ScalarKind.Bool) {
			return this.combined(BinaryOp.NotEqual, from, literalLeaf(from.scalar, 0.0));
		}
		if (from.scalar != ScalarKind.F32) {
			return computedLeaf(to, castNode(to, this.use(from), this.at));
		}
		const signed = to == ScalarKind.I32;
		const fits = this.bounded(
			this.held(from),
			literalLeaf(ScalarKind.F32, signed ? -2147483648.0 : 0.0),
			literalLeaf(ScalarKind.F32, signed ? INT32_LAST_FLOAT : UINT32_LAST_FLOAT),
		);
		return computedLeaf(to, castNode(to, this.use(fits), this.at));
	}

	varying(k: int32): Leaf {
		return computedLeaf(ScalarKind.F32, this.stageElement("varyings", k));
	}

	stageField(field: string): Node {
		return memberNode(identifier("stage", this.at), field, this.at);
	}

	// A fragment's @builtin(position).
	pixelPlace(): Leaf[] {
		return ["pixelX", "pixelY", "pixelDepth", "pixelShare"].map((field) =>
			computedLeaf(ScalarKind.F32, this.stageField(field)),
		);
	}

	frontFacing(): Leaf {
		return computedLeaf(ScalarKind.Bool, this.stageField("frontFacing"));
	}

	// How much varying k changes from a pixel to the next one along `field`'s axis.
	slope(field: string, k: int32): Leaf {
		return computedLeaf(ScalarKind.F32, this.stageElement(field, k));
	}

	uniform(at: int32, moved: Leaf | null): Leaf {
		const uniforms = memberNode(identifier("stage", this.at), "uniforms", this.at);
		const place =
			moved == null
				? integerNode(at, this.at)
				: binaryNode("+", integerNode(at, this.at), this.use(moved), this.at);
		return computedLeaf(ScalarKind.F32, elementNode(uniforms, place, this.at));
	}

	sampled(texture: int32, sampler: int32, u: Leaf, v: Leaf): Leaf[] {
		const stage = identifier("stage", this.at);
		const call = callNode(
			memberNode(stage, "sample", this.at),
			[
				stage,
				integerNode(texture, this.at),
				integerNode(sampler, this.at),
				this.use(u),
				this.use(v),
			],
			this.at,
		);
		this.out.push(stepNode(call, this.at));
		return [0, 1, 2, 3].map((i) =>
			this.held(computedLeaf(ScalarKind.F32, this.stageElement("texel", i as int32))),
		);
	}

	// One texel, unfiltered, at whole coordinates of a layer of the bound view's first level.
	loaded(texture: int32, scalar: ScalarKind, x: Leaf, y: Leaf, layer: Leaf): Leaf[] {
		const stage = identifier("stage", this.at);
		const call = callNode(
			memberNode(stage, "load", this.at),
			[stage, integerNode(texture, this.at), this.use(x), this.use(y), this.use(layer)],
			this.at,
		);
		this.out.push(stepNode(call, this.at));
		const field = scalar == ScalarKind.F32 ? "texel" : "words";
		return [0, 1, 2, 3].map((i) => {
			const read = this.stageElement(field, i as int32);
			const given = scalar == ScalarKind.I32 ? castNode(scalar, read, this.at) : read;
			return this.held(computedLeaf(scalar, given));
		});
	}

	// A texture's "widthOf" or "heightOf".
	sizeNode(name: string, texture: int32): Node {
		const stage = identifier("stage", this.at);
		return callNode(
			memberNode(stage, name, this.at),
			[stage, integerNode(texture, this.at)],
			this.at,
		);
	}

	size(name: string, texture: int32, scalar: ScalarKind): Leaf {
		const count = this.sizeNode(name, texture);
		return computedLeaf(scalar, scalar == ScalarKind.I32 ? count : castNode(scalar, count, this.at));
	}

	give(value: Node): void {
		this.out.push(returnNode(value, this.at));
	}
}
