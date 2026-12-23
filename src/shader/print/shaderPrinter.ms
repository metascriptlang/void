import {
	AssignOp,
	ExprKind,
	ScalarKind,
	ShaderCase,
	ShaderExpr,
	ShaderFunction,
	ShaderModule,
	ShaderStage,
	ShaderStmt,
	ShaderType,
	ShaderTypeKind,
	StmtKind,
	TextureShape,
	scalarType,
	vectorType,
} from "../ir";
import { claimName } from "../names";

const SWIZZLE = "xyzw";

export function swizzleText(components: int32[]): string {
	return components.map((c) => SWIZZLE.substring(c, c + 1)).join("");
}

export function lanes(first: int32, count: int32): string {
	return SWIZZLE.substring(first, first + count);
}

export function isNone(e: ShaderExpr): boolean {
	return e.type.kind == ShaderTypeKind.Void;
}

export function isSquareMatrix(t: ShaderType): boolean {
	return t.kind == ShaderTypeKind.Matrix && t.columns == t.rows;
}

export function isScalarKind(t: ShaderType, s: ScalarKind): boolean {
	return (t.kind == ShaderTypeKind.Scalar || t.kind == ShaderTypeKind.Vector) && t.scalar == s;
}

export function assignOperator(op: AssignOp): string {
	return match (op) {
		AssignOp.Set => "=",
		AssignOp.Add => "+=",
		AssignOp.Sub => "-=",
		AssignOp.Mul => "*=",
		AssignOp.Div => "/=",
		AssignOp.Mod => "%=",
		AssignOp.Increment => "++",
		AssignOp.Decrement => "--",
	};
}

export abstract class ShaderPrinter {
	module: ShaderModule = new ShaderModule();
	stage: ShaderStage = ShaderStage.Vertex;
	error: string = "";
	reserved: string[] = [];
	globals: string[] = [];
	structNames: string[] = [];
	fieldNames: string[][] = [];
	constantNames: string[] = [];
	resourceNames: string[] = [];
	ioNames: string[] = [];
	functionNames: string[] = [];
	workgroupNames: string[] = [];
	privateNames: string[] = [];
	fn: ShaderFunction = new ShaderFunction();
	scope: string[] = [];
	params: string[] = [];
	locals: string[] = [];
	lines: string[] = [];
	depth: int32 = 0;

	abstract printer(): string;
	abstract language(): string;
	abstract typeName(t: ShaderType): string;
	abstract expr(e: ShaderExpr): string;
	abstract letText(s: ShaderStmt): string;
	abstract assignment(s: ShaderStmt): string;
	abstract emit(text: string): void;
	abstract open(head: string): void;
	abstract otherwise(): void;
	abstract arms(cases: ShaderCase[]): void;

	fail(message: string): string {
		if (this.error == "") { this.error = this.printer() + ": " + message; }
		return "";
	}

	over(m: ShaderModule, stage: ShaderStage): void {
		this.module = m;
		this.stage = stage;
		this.structNames = m.structs.map((_s) => "");
		this.fieldNames = m.structs.map((_s) => []);
		this.constantNames = m.constants.map((_c) => "");
		this.resourceNames = m.resources.map((_r) => "");
		this.ioNames = m.ios.map((_io) => "");
		this.functionNames = m.functions.map((_f) => "");
		this.workgroupNames = m.workgroups.map((_w) => "");
		this.privateNames = m.privates.map((_v) => "");
	}

	isReserved(name: string): boolean { return this.reserved.includes(name); }

	claim(taken: string[], name: string): string {
		return claimName(taken, (n) => this.isReserved(n), name);
	}

	claimStruct(index: int32): void {
		const s = this.module.structs[index];
		this.structNames[index] = this.claim(this.globals, s.name);
		let fields: string[] = [];
		for (const f of s.members) { this.claim(fields, f.name); }
		this.fieldNames[index] = fields;
	}

	enter(f: ShaderFunction): void {
		this.fn = f;
		this.scope = this.globals.map((n) => n);
		this.params = f.params.map((x) => this.claim(this.scope, x.name));
		this.locals = f.locals.map((x) => this.claim(this.scope, x.name));
		this.lines = [];
		this.depth = 1;
	}

	bodyText(stmts: ShaderStmt[]): string {
		this.statements(stmts);
		return this.lines.map((line) => line + "\n").join("");
	}

	args(list: ShaderExpr[]): string { return list.map((a) => this.expr(a)).join(", "); }

	declaredName(e: ShaderExpr): string {
		return match (e.kind) {
			ExprKind.Local => this.locals[e.index],
			ExprKind.Param => this.params[e.index],
			ExprKind.Constant => this.constantNames[e.index],
			ExprKind.Workgroup => this.workgroupNames[e.index],
			ExprKind.Private => this.privateNames[e.index],
			_ => this.fail("internal: a " + e.kind.toString() + " names no declaration"),
		};
	}

	splitTypes(t: ShaderType): [string, string] {
		const half = (s: ScalarKind) =>
			this.typeName(t.rows == 1 ? scalarType(s) : vectorType(s, t.rows));
		const fract = half(ScalarKind.F32);
		return [fract, t.kind == ShaderTypeKind.ModfResult ? fract : half(ScalarKind.I32)];
	}

	storedValue(e: ShaderExpr): ShaderExpr | null {
		const o = e.operands;
		const wanted = o.length > 0 && o[0].type.shape == TextureShape.D2Array ? 4 : 3;
		if (o.length == wanted && o[0].type.kind == ShaderTypeKind.StorageTexture) {
			return o[wanted - 1];
		}
		this.fail("TextureStore takes a storage texture, coordinates, a layer of an array, and a " +
			"value");
		return null;
	}

	compound(target: string, s: ShaderStmt): string {
		const op = assignOperator(s.assign);
		const steps = s.assign == AssignOp.Increment || s.assign == AssignOp.Decrement;
		return steps ? target + op : target + " " + op + " " + this.expr(s.expr);
	}

	callText(e: ShaderExpr): string { return this.expr(e); }

	simple(s: ShaderStmt): string {
		return match (s.kind) {
			StmtKind.Let => this.letText(s),
			StmtKind.Assign => this.assignment(s),
			StmtKind.Call => this.callText(s.expr),
			_ => this.fail(s.kind.toString() + " is no simple statement"),
		};
	}

	statements(stmts: ShaderStmt[]): void {
		for (const s of stmts) { this.statement(s); }
	}

	statement(s: ShaderStmt): void {
		match (s.kind) {
			StmtKind.Block => {
				this.open("");
				this.statements(s.body);
				this.close();
			},
			StmtKind.Let | StmtKind.Assign | StmtKind.Call => this.emit(this.simple(s) + ";"),
			StmtKind.If => {
				this.open("if (" + this.expr(s.expr) + ")");
				this.statements(s.body);
				if (s.otherwise.length > 0) {
					this.otherwise();
					this.statements(s.otherwise);
				}
				this.close();
			},
			StmtKind.FeatureIf => {
				this.fail("a feature branch is still undecided: specialize the module first");
			},
			StmtKind.While => {
				this.open("while (" + this.expr(s.expr) + ")");
				this.statements(s.body);
				this.close();
			},
			StmtKind.For => this.forLoop(s),
			StmtKind.Switch => {
				this.open("switch (" + this.expr(s.expr) + ")");
				this.arms(s.cases);
				this.close();
			},
			StmtKind.Break => this.emit("break;"),
			StmtKind.Continue => this.emit("continue;"),
			StmtKind.Return => this.emit(isNone(s.expr) ? "return;" :
				"return " + this.expr(s.expr) + ";"),
			StmtKind.Discard => this.emit(this.discardText() + ";"),
		}
	}

	discardText(): string { return "discard"; }

	close(): void {
		this.depth -= 1;
		this.emit("}");
	}

	forLoop(s: ShaderStmt): void {
		if (s.update.some((u) => u.kind != StmtKind.Assign && u.kind != StmtKind.Call)) {
			this.fail("a for update that is no assignment or call");
			return;
		}
		const update = s.update.map((u) => this.simple(u)).join(", ");
		const condition = isNone(s.expr) ? "" : this.expr(s.expr);
		const wrapped = s.init.length > 1;
		if (wrapped) {
			this.open("");
			for (const i of s.init) { this.emit(this.simple(i) + ";"); }
		}
		const init = s.init.length == 1 ? this.simple(s.init[0]) : "";
		this.open("for (" + init + "; " + condition + "; " + update + ")");
		this.statements(s.body);
		this.close();
		if (wrapped) { this.close(); }
	}

	fencedLoad(s: ShaderStmt, barrier: string): void {
		this.emit(barrier + ";");
		this.emit(this.simple(s) + ";");
		this.emit(barrier + ";");
	}
}
