import { ShaderExpr } from "./expression";
import { ShaderFunction, ShaderModule } from "./module";
import { ShaderCase, ShaderStmt } from "./statement";

export function exprWith(e: ShaderExpr, operands: ShaderExpr[]): ShaderExpr {
	let c = new ShaderExpr();
	c.kind = e.kind;
	c.type = e.type;
	c.value = e.value;
	c.index = e.index;
	c.member = e.member;
	c.unary = e.unary;
	c.binary = e.binary;
	c.intrinsic = e.intrinsic;
	c.components = e.components;
	c.rgba = e.rgba;
	c.operands = operands;
	return c;
}

export function stmtWith(
	s: ShaderStmt,
	nested: (stmts: ShaderStmt[]) => ShaderStmt[],
): ShaderStmt {
	let c = new ShaderStmt();
	c.kind = s.kind;
	c.local = s.local;
	c.assign = s.assign;
	c.target = s.target;
	c.expr = s.expr;
	c.condition = s.condition;
	c.init = nested(s.init);
	c.update = nested(s.update);
	c.body = nested(s.body);
	c.otherwise = nested(s.otherwise);
	c.cases = s.cases.map((arm) => {
		let k = new ShaderCase();
		k.labels = arm.labels;
		k.isDefault = arm.isDefault;
		k.body = nested(arm.body);
		return k;
	});
	return c;
}

export function functionWith(f: ShaderFunction, body: ShaderStmt[]): ShaderFunction {
	let c = new ShaderFunction();
	c.name = f.name;
	c.params = f.params;
	c.locals = f.locals;
	c.result = f.result;
	c.condition = f.condition;
	c.body = body;
	return c;
}

export function moduleWith(m: ShaderModule, functions: ShaderFunction[]): ShaderModule {
	let c = new ShaderModule();
	c.features = m.features;
	c.structs = m.structs;
	c.constants = m.constants;
	c.resources = m.resources;
	c.ios = m.ios;
	c.entries = m.entries;
	c.declarations = m.declarations;
	c.workgroups = m.workgroups;
	c.privates = m.privates;
	c.functions = functions;
	return c;
}
