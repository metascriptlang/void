import { Node } from "std/meta";
import { BinaryOp, ScalarKind, ShaderExpr, ShaderFunction, ShaderModule, ShaderStage } from "../ir";
import { BlockMember } from "../blockMember";
import { StructLayout, storageElementLayout } from "../layout";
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
	isLiteral,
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
	derives: boolean = false;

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

	elementOf(resource: int32): StructLayout {
		const layout = storageElementLayout(this.module, resource);
		if (!layout.ok) {
			this.fail(layout.error);
			return { name: "", offsets: [], size: 4, align: 4 };
		}
		return layout.value;
	}

	elementBytes(resource: int32): int32 {
		return this.elementOf(resource).size;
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

	// Of a number and no number, the number (D3D11.3 functional specification, 22.10.10).
	extreme(op: BinaryOp, a: Leaf, b: Leaf): Leaf {
		const left = this.held(a);
		const right = this.held(b);
		const first = this.combined(op, left, right);
		if (isLiteral(right) || left.scalar != ScalarKind.F32) {
			return this.chosen(first, left, right);
		}
		if (isLiteral(left)) {
			return this.chosen(this.combined(op, right, left), right, left);
		}
		const none = this.combined(BinaryOp.NotEqual, right, right);
		return this.chosen(this.combined(BinaryOp.LogicalOr, first, none), left, right);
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

	// A question to the device the stage runs on (GPUCpuReads).
	asked(name: string, args: Node[]): Node {
		const stage = identifier("stage", this.at);
		const device = memberNode(stage, "device", this.at);
		return callNode(memberNode(device, name, this.at), [stage].concat(args), this.at);
	}

	texel(scalar: ScalarKind): Leaf[] {
		const field = scalar == ScalarKind.F32 ? "texel" : "words";
		return [0, 1, 2, 3].map((i) => {
			const read = this.stageElement(field, i as int32);
			const given = scalar == ScalarKind.I32 ? castNode(scalar, read, this.at) : read;
			return this.held(computedLeaf(scalar, given));
		});
	}

	bindings(texture: int32, sampler: int32): Node[] {
		return [integerNode(texture, this.at), integerNode(sampler, this.at)];
	}

	sampled(texture: int32, sampler: int32, u: Leaf, v: Leaf): Leaf[] {
		const args = this.bindings(texture, sampler).concat([this.use(u), this.use(v)]);
		this.out.push(stepNode(this.asked("sample", args), this.at));
		return this.texel(ScalarKind.F32);
	}

	// `name` is "sampleBias" or "sampleLevel", and `amount` what it is given.
	sampledAt(name: string, texture: int32, sampler: int32, place: Leaf[], amount: Leaf): Leaf[] {
		const given = this.held(amount);
		this.setPlace(place);
		const args = this.bindings(texture, sampler).concat([this.use(given)]);
		this.out.push(stepNode(this.asked(name, args), this.at));
		return this.texel(ScalarKind.F32);
	}

	compared(texture: int32, sampler: int32, place: Leaf[], depth: Leaf): Leaf {
		const given = this.held(depth);
		this.setPlace(place);
		const args = this.bindings(texture, sampler).concat([this.use(given)]);
		return this.held(computedLeaf(ScalarKind.F32, this.asked("compare", args)));
	}

	setPlace(place: Leaf[]): void {
		for (let i = 0; i < place.length; i++) {
			this.storeStage("place", i as int32, place[i]);
		}
	}

	// One texel, unfiltered, at the whole coordinates x, y, layer and level.
	loaded(texture: int32, scalar: ScalarKind, place: Leaf[]): Leaf[] {
		const args = [integerNode(texture, this.at)].concat(place.map((leaf) => this.use(leaf)));
		this.out.push(stepNode(this.asked("load", args), this.at));
		return this.texel(scalar);
	}

	// What `name` of GPUCpuReads counts of a texture or a storage buffer.
	counted(name: string, resource: int32, level: Leaf[]): Leaf {
		const args = [integerNode(resource, this.at)].concat(level.map((leaf) => this.use(leaf)));
		return computedLeaf(ScalarKind.I32, this.asked(name, args));
	}

	stored(buffer: int32, scalar: ScalarKind, at: Leaf): Leaf {
		const args = [integerNode(buffer, this.at), this.use(at)];
		if (scalar == ScalarKind.F32) {
			return computedLeaf(scalar, this.asked("floatAt", args));
		}
		const word = this.asked("wordAt", args);
		return computedLeaf(scalar, scalar == ScalarKind.I32 ? castNode(scalar, word, this.at) : word);
	}

	// How much a computed value changes to the quad's next pixel: "slopeX" right, "slopeY" down.
	derived(name: string, value: Leaf): Leaf {
		this.derives = true;
		return this.held(computedLeaf(ScalarKind.F32, this.asked(name, [this.use(value)])));
	}

	give(value: Node): void {
		this.out.push(returnNode(value, this.at));
	}
}
