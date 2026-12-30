import { Node, NodeKind, createNodeAt } from "std/meta";
import {
	AssignOp,
	BinaryOp,
	ExprKind,
	ScalarKind,
	ShaderExpr,
	ShaderFunction,
	ShaderStmt,
	ShaderTypeKind,
	StmtKind,
} from "../ir";
import { applied } from "./binary";
import { CpuWriter, Frame } from "./cpuWriter";
import { valueOf } from "./expressions";
import {
	Leaf,
	binaryNode,
	blockNode,
	leafScalars,
	literalLeaf,
	literalNode,
	memberLeaf,
	unaryNode,
} from "./leaf";
import { returns, writtenRoots } from "./written";

// Writes one stage as the statements of a MetaScript function over a GPUCpuStage: every vector is
// its scalars and every helper is written where it is called, so the C compiler sees plain floats.
export class CpuPrinter extends CpuWriter {
	constructor(at: Node) {
		super(at);
	}

	value(e: ShaderExpr): Leaf[] {
		return valueOf(this, e);
	}

	call(f: ShaderFunction, args: Leaf[][]): Leaf[] {
		const outer = this.frame;
		const own = new Frame();
		const writtenParams: int32[] = [];
		writtenRoots(f.body, ExprKind.Param, writtenParams);
		writtenRoots(f.body, ExprKind.Local, own.writtenLocals);
		for (let i = 0; i < args.length; i++) {
			own.params.push(
				writtenParams.includes(i)
					? args[i].map((leaf) => this.variable(leaf))
					: this.heldAll(args[i]),
			);
		}
		own.locals = f.locals.map((): Leaf[] => []);
		const last = f.body.length - 1;
		if (last >= 0 && f.body[last].kind == StmtKind.Return && !returns(f.body.slice(0, last))) {
			this.frame = own;
			this.statements(f.body.slice(0, last));
			const value = this.heldAll(this.value(f.body[last].expr));
			this.frame = outer;
			return value;
		}
		own.result = leafScalars(this.module, f.result).map((scalar) =>
			this.variable(literalLeaf(scalar, 0.0)),
		);
		own.label = this.newName("done");
		const body = this.within(() => {
			this.frame = own;
			this.statements(f.body);
			this.frame = outer;
		});
		this.loop(own.label, body, false);
		return own.result;
	}

	statements(stmts: ShaderStmt[]): void {
		for (const s of stmts) {
			this.statement(s);
		}
	}

	nested(stmts: ShaderStmt[]): Node[] {
		return this.within(() => this.statements(stmts));
	}

	statement(s: ShaderStmt): void {
		match (s.kind) {
			StmtKind.Block => {
				this.out.push(blockNode(this.nested(s.body), this.at));
			},
			StmtKind.Let => this.declare(s),
			StmtKind.Assign => this.assign(s),
			StmtKind.Call => {
				this.heldAll(this.value(s.expr));
			},
			StmtKind.If => {
				const test = this.use(this.value(s.expr)[0]);
				this.branch(test, this.nested(s.body), this.nested(s.otherwise));
			},
			StmtKind.While | StmtKind.For => this.repeat(s),
			StmtKind.Switch => this.choose(s),
			StmtKind.Break => this.leaveTo(this.frame.breaks),
			StmtKind.Continue => this.leaveTo(this.frame.continues),
			StmtKind.Return => {
				const value = this.heldAll(this.value(s.expr));
				for (let i = 0; i < value.length; i++) {
					this.store(this.frame.result[i], value[i]);
				}
				this.leave(this.frame.label);
			},
			StmtKind.Discard => this.give(literalNode(ScalarKind.Bool, 0.0, this.at)),
			StmtKind.FeatureIf => this.fail("a feature branch is still undecided"),
		};
	}

	leaveTo(labels: string[]): void {
		if (labels.length == 0) {
			this.fail("a break or continue outside a loop");
			return;
		}
		this.leave(labels[labels.length - 1]);
	}

	declare(s: ShaderStmt): void {
		const value =
			s.expr.type.kind == ShaderTypeKind.Void
				? leafScalars(this.module, s.target.type).map((scalar) => literalLeaf(scalar, 0.0))
				: this.value(s.expr);
		this.frame.locals[s.local] = value.map((leaf) =>
			this.frame.writtenLocals.includes(s.local) || !leaf.fixed
				? this.variable(leaf)
				: this.held(leaf),
		);
	}

	assign(s: ShaderStmt): void {
		const to = this.place(s.target);
		const steps = s.assign == AssignOp.Increment || s.assign == AssignOp.Decrement;
		const given = steps ? [literalLeaf(to[0].scalar, 1.0)] : this.value(s.expr);
		const op = match (s.assign) {
			AssignOp.Set | AssignOp.Add | AssignOp.Increment => BinaryOp.Add,
			AssignOp.Sub | AssignOp.Decrement => BinaryOp.Sub,
			AssignOp.Mul => BinaryOp.Mul,
			AssignOp.Div => BinaryOp.Div,
			AssignOp.Mod => BinaryOp.Mod,
		};
		if (s.assign == AssignOp.Mul && s.expr.type.kind == ShaderTypeKind.Matrix) {
			this.fail("an assignment multiplied by a matrix");
			return;
		}
		const value = s.assign == AssignOp.Set ? given : applied(this, op, to, given);
		const kept = value.length > 1 ? this.heldAll(value) : value;
		for (let i = 0; i < to.length; i++) {
			this.store(to[i], kept[i]);
		}
	}

	place(e: ShaderExpr): Leaf[] {
		if (e.kind == ExprKind.Local) {
			return this.frame.locals[e.index];
		}
		if (e.kind == ExprKind.Param) {
			return this.frame.params[e.index];
		}
		if (e.kind == ExprKind.Io) {
			return this.ios[e.index];
		}
		if (e.kind == ExprKind.Swizzle) {
			const whole = this.place(e.operands[0]);
			return e.components.map((c) => whole[c]);
		}
		if (e.kind == ExprKind.Field) {
			const first = memberLeaf(this.module, e.operands[0].type, e.index);
			const count = leafScalars(this.module, e.type).length;
			return this.place(e.operands[0]).slice(first, first + count);
		}
		return this.refused("an assignment to a " + e.kind.toString());
	}

	repeat(s: ShaderStmt): void {
		const around = this.within(() => {
			this.statements(s.init);
			const end = this.newName("loop");
			const next = this.newName("next");
			const body = this.within(() => {
				if (s.expr.type.kind != ShaderTypeKind.Void) {
					const test = this.use(this.value(s.expr)[0]);
					this.branch(
						unaryNode("!", test, this.at),
						this.within(() => this.leave(end)),
						[],
					);
				}
				this.frame.breaks.push(end);
				this.frame.continues.push(next);
				const once = this.nested(s.body);
				this.frame.breaks.pop();
				this.frame.continues.pop();
				this.loop(next, once, false);
				this.statements(s.update);
			});
			this.loop(end, body, true);
		});
		this.out.push(blockNode(around, this.at));
	}

	choose(s: ShaderStmt): void {
		const on = this.held(this.value(s.expr)[0]);
		const end = this.newName("chosen");
		this.frame.breaks.push(end);
		const body = this.within(() => {
			for (const isDefault of [false, true]) {
				for (const arm of s.cases) {
					if (arm.isDefault != isDefault) {
						continue;
					}
					const own = this.nested(arm.body);
					own.push(
						createNodeAt(NodeKind.BreakStmt, { breakLabel: end }, this.at.location),
					);
					if (isDefault) {
						for (const node of own) {
							this.out.push(node);
						}
						continue;
					}
					let test = binaryNode(
						"==",
						this.use(on),
						this.use(this.value(arm.labels[0])[0]),
						this.at,
					);
					for (const label of arm.labels.slice(1)) {
						test = binaryNode(
							"||",
							test,
							binaryNode("==", this.use(on), this.use(this.value(label)[0]), this.at),
							this.at,
						);
					}
					this.branch(test, own, []);
				}
			}
		});
		this.frame.breaks.pop();
		this.loop(end, body, false);
	}
}
