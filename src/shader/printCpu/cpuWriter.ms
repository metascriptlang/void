import { Node, NodeKind, createNodeAt } from "std/meta";
import { ShaderExpr, ShaderFunction, ShaderModule, ShaderStage } from "../ir";
import { BlockMember } from "../blockMember";
import { integerNode } from "../nodes";
import {
	Leaf,
	binaryNode,
	blockNode,
	elementNode,
	identifier,
	literalNode,
	memberNode,
	namedLeaf,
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
	abstract call(f: ShaderFunction, args: Leaf[][]): Leaf[];

	fail(message: string): void {
		if (this.error == "") {
			this.error = message;
		}
	}

	refused(message: string): Leaf[] {
		this.fail(message);
		return [];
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

	// A leaf that may be read more than once: an expression is stored in a constant first.
	held(leaf: Leaf): Leaf {
		if (leaf.node == null) {
			return leaf;
		}
		const name = this.newName("t");
		this.out.push(variableNode(name, leaf.scalar, this.use(leaf), true, this.at));
		return namedLeaf(leaf.scalar, name, true);
	}

	heldAll(leaves: Leaf[]): Leaf[] {
		return leaves.map((leaf) => this.held(leaf));
	}

	variable(value: Leaf): Leaf {
		const name = this.newName("v");
		this.out.push(variableNode(name, value.scalar, this.use(value), false, this.at));
		return namedLeaf(value.scalar, name, false);
	}

	store(to: Leaf, value: Leaf): void {
		this.out.push(
			createNodeAt(
				NodeKind.ExprStmt,
				{
					expr: binaryNode("=", identifier(to.name, this.at), this.use(value), this.at),
				},
				this.at.location,
			),
		);
	}

	stageElement(field: string, index: int32): Node {
		return elementNode(
			memberNode(identifier("stage", this.at), field, this.at),
			integerNode(index, this.at),
			this.at,
		);
	}

	storeStage(field: string, index: int32, value: Leaf): void {
		this.out.push(
			createNodeAt(
				NodeKind.ExprStmt,
				{
					expr: binaryNode(
						"=",
						this.stageElement(field, index),
						this.use(value),
						this.at,
					),
				},
				this.at.location,
			),
		);
	}

	within(write: () => void): Node[] {
		const outer = this.out;
		this.out = [];
		write();
		const inner = this.out;
		this.out = outer;
		return inner;
	}

	branch(condition: Node, yes: Node[], no: Node[]): void {
		this.out.push(
			createNodeAt(
				NodeKind.IfStmt,
				{
					condition: condition,
					consequent: blockNode(yes, this.at),
					alternate: blockNode(no, this.at),
					thenSharesScope: false,
					elseSharesScope: false,
					endsLoopTest: false,
				},
				this.at.location,
			),
		);
	}

	leave(label: string): void {
		this.out.push(createNodeAt(NodeKind.BreakStmt, { breakLabel: label }, this.at.location));
	}

	loop(label: string, body: Node[], again: boolean): void {
		this.out.push(
			createNodeAt(
				NodeKind.DoWhileStmt,
				{
					doBody: blockNode(body, this.at),
					doCondition: createNodeAt(
						NodeKind.BooleanLiteral,
						{ boolValue: again },
						this.at.location,
					),
					dwLabel: label,
					dwSwitchWrapper: false,
				},
				this.at.location,
			),
		);
	}

	give(value: Node): void {
		this.out.push(createNodeAt(NodeKind.ReturnStmt, { argument: value }, this.at.location));
	}
}
