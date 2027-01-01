// A stage whose feature branches are asked while it runs: each becomes a test of a flag in a uniform
// block, so a CPU build (-d:voidCpu) holds one function for all the rows of a program table that
// differ in features alone, where another target prints a text for each row.
import {
	BinaryOp,
	Builtin,
	ConditionKind,
	DeclarationKind,
	ExprKind,
	FeatureCondition,
	IoDirection,
	ShaderConstant,
	ShaderDeclaration,
	ShaderExpr,
	ShaderField,
	ShaderModule,
	ShaderResource,
	ShaderStage,
	ShaderStmt,
	ShaderStruct,
	ScalarKind,
	StmtKind,
	UnaryOp,
	binaryOf,
	exprOf,
	literal,
	scalarType,
	stmtOf,
	structType,
} from "./ir";
import { SPEC_PREFIX } from "./specNames";
import { stmtWith } from "./ir/copy";
import { irFromText, irText } from "./irText";

export const OPEN_FEATURES = "openFeatures";
// No group binds the block: a CPU build writes its flags beside the bound ones.
const OPEN_BINDING = 7;

class Opening {
	features: string[] = [];
	resource: int32 = -1;
	// The module constant of each flag where a pipeline fixes them (specializedStage).
	constants: int32[] = [];
}

function memberName(feature: string): string {
	return "open" + feature;
}

function isOpen(o: Opening, c: FeatureCondition): boolean {
	return c.kind == ConditionKind.Feature
		? o.features.includes(c.feature)
		: c.operands.some((inner) => isOpen(o, inner));
}

function flagOf(o: Opening, feature: string): ShaderExpr {
	const boolean = scalarType(ScalarKind.Bool);
	const member = o.features.indexOf(feature) as int32;
	if (member < 0) {
		return literal(boolean, 0.0);
	}
	const float = scalarType(ScalarKind.F32);
	if (o.constants.length > 0) {
		const held = exprOf(ExprKind.Constant, float, o.constants[member], []);
		return binaryOf(BinaryOp.Greater, boolean, held, literal(float, 0.0));
	}
	const flag = exprOf(ExprKind.BlockMember, float, o.resource, []);
	flag.member = member;
	return binaryOf(BinaryOp.Greater, boolean, flag, literal(float, 0.0));
}

function testOf(o: Opening, c: FeatureCondition): ShaderExpr {
	const boolean = scalarType(ScalarKind.Bool);
	const all = c.kind == ConditionKind.All;
	return match (c.kind) {
		ConditionKind.Always => literal(boolean, 1.0),
		ConditionKind.Feature => flagOf(o, c.feature),
		ConditionKind.Not => {
			const turned = exprOf(ExprKind.Unary, boolean, -1, [testOf(o, c.operands[0])]);
			turned.unary = UnaryOp.Not;
			turned;
		},
		ConditionKind.All | ConditionKind.Any => {
			let test = testOf(o, c.operands[0]);
			for (const inner of c.operands.slice(1)) {
				const op = all ? BinaryOp.LogicalAnd : BinaryOp.LogicalOr;
				test = binaryOf(op, boolean, test, testOf(o, inner));
			}
			test;
		},
	};
}

function openedStmts(o: Opening, stmts: ShaderStmt[]): ShaderStmt[] {
	return stmts.map((s) => {
		const c = stmtWith(s, (nested) => openedStmts(o, nested));
		if (s.kind == StmtKind.FeatureIf && isOpen(o, s.condition)) {
			c.kind = StmtKind.If;
			c.expr = testOf(o, s.condition);
			c.condition = new FeatureCondition();
		}
		return c;
	});
}

// What only some rows declare is declared in all of them.
function declared(o: Opening, c: FeatureCondition): FeatureCondition {
	return isOpen(o, c) ? new FeatureCondition() : c;
}

function openBlock(m: ShaderModule, o: Opening): void {
	const block = new ShaderStruct();
	block.name = "OpenFeatures";
	block.members = o.features.map((feature) => {
		const flag = new ShaderField();
		flag.name = memberName(feature);
		flag.type = scalarType(ScalarKind.F32);
		return flag;
	});
	const place = new ShaderDeclaration();
	place.kind = DeclarationKind.Struct;
	place.index = m.structs.length as int32;
	const held = new ShaderResource();
	held.name = OPEN_FEATURES;
	held.binding = OPEN_BINDING;
	held.type = structType(place.index);
	m.structs.push(block);
	m.declarations = [place].concat(m.declarations);
	o.resource = m.resources.length as int32;
	m.resources.push(held);
}

function declareConstants(m: ShaderModule, o: Opening): void {
	for (const feature of o.features) {
		const flag = new ShaderConstant();
		flag.name = SPEC_PREFIX + feature;
		flag.type = scalarType(ScalarKind.F32);
		flag.value = literal(flag.type, 0.0);
		const place = new ShaderDeclaration();
		place.kind = DeclarationKind.Constant;
		place.index = m.constants.length as int32;
		o.constants.push(place.index);
		m.constants.push(flag);
		m.declarations = [place].concat(m.declarations);
	}
}

function opened(m: ShaderModule, features: string[], specialized: boolean = false): Opening {
	const o = new Opening();
	o.features = features;
	if (specialized) { declareConstants(m, o); } else { openBlock(m, o); }
	for (const f of m.functions) {
		f.body = openedStmts(o, f.body);
		f.condition = declared(o, f.condition);
	}
	for (const r of m.resources) {
		r.condition = declared(o, r.condition);
	}
	for (const io of m.ios) {
		io.condition = declared(o, io.condition);
	}
	return o;
}

export function openedStage(text: string, features: string[]): Result<string, string> {
	const m = try irFromText(text);
	opened(m, features);
	return Result.ok(irText(m));
}

// A stage whose `features` branches test a constant the pipeline fixes: one stored text serves
// every combination of them, and the driver folds the branch.
export function specializedStage(text: string, features: string[]): Result<string, string> {
	const m = try irFromText(text);
	opened(m, features, true);
	return Result.ok(irText(m));
}

// A segment linked into the rows with `feature`: in the others its hook gives back what it took.
export function openedSegment(
	text: string,
	features: string[],
	feature: string,
): Result<string, string> {
	const m = try irFromText(text);
	const o = opened(m, features);
	const hook = m.functions[m.functions.length - 1];
	const asked = stmtOf(StmtKind.If, flagOf(o, feature), hook.body);
	const taken = exprOf(ExprKind.Param, hook.params[0].type, 0, []);
	hook.body = [asked, stmtOf(StmtKind.Return, taken, [])];
	return Result.ok(irText(m));
}

// The feature a row has when it declares each input of the vertex stage a buffer fills, by place in
// `features`, -1 for an input every row declares. One of a feature no row has is left out, as linking
// leaves it out of the program.
export function inputGates(text: string, features: string[]): Result<int32[], string> {
	const m = try irFromText(text);
	const gates: int32[] = [];
	for (const io of m.ios) {
		const filled =
			io.stage == ShaderStage.Vertex &&
			io.direction == IoDirection.In &&
			io.builtin == Builtin.None;
		if (!filled) {
			continue;
		}
		if (io.condition.kind == ConditionKind.Always) {
			gates.push(-1);
		} else if (io.condition.kind == ConditionKind.Feature) {
			const at = features.indexOf(io.condition.feature) as int32;
			if (at >= 0) {
				gates.push(at);
			}
		} else {
			return Result.err(`the input ${io.name} of rows with more than one feature`);
		}
	}
	return Result.ok(gates);
}
