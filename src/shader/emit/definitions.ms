import {
	DeclKind,
	FunctionDeclData,
	IdentifierData,
	Node,
	NodeKind,
	SymbolKind,
	TypeFunctionData,
	VariableDeclData,
	childAt,
	childCount,
	getImpl,
	getType,
	symKind,
} from "std/meta";
import { DeclarationKind, ShaderConstant, ShaderField, ShaderFunction } from "../ir";
import { checkName } from "./claims";
import { lower } from "./expressions";
import { addFunction } from "./featureReads";
import { FunctionScope, Lowering, declare, indexOfKey } from "./lowering";
import { shaderField } from "./members";
import { fail } from "./refusal";
import { declKey, declaration } from "./scope";
import { isInterface } from "./stageEntry";
import { lowerBody } from "./statements";
import { inVocabulary } from "./typeNodes";
import { valueType } from "./valueTypes";

export @comptime function gather(
	this l: Lowering,
	n: Node,
	module: string,
	locals: string[],
	constant: Node | null,
): void {
	if (n.kind == NodeKind.VariableDecl) { locals.push(declKey(module, n)); }
	if (n.kind == NodeKind.Identifier && n.resolvedSym != null &&
		!l.types.inVocabulary(n.resolvedSym.modulePath)) {
		const kind = symKind(n);
		if (kind == SymbolKind.Function) {
			if (constant != null) {
				fail(constant, "module constant '" + (constant as VariableDeclData).declName +
					"' calls '" + (n as IdentifierData).name +
					"', and a GLSL constant takes a constant expression");
			}
			l.defineFunction(n);
		} else if (kind == SymbolKind.Variable &&
			!locals.includes(declKey(n.resolvedSym.modulePath, declaration(n)))) {
			l.defineVariable(n);
		}
	}
	for (let i = 0; i < childCount(n); i++) { l.gather(childAt(n, i), module, locals, constant); }
}

@comptime function defineVariable(this l: Lowering, n: Node): void {
	const decl = declaration(n);
	const module = n.resolvedSym!.modulePath;
	const key = declKey(module, decl);
	if (indexOfKey(l.constants, key) >= 0 || indexOfKey(l.workgroups, key) >= 0) { return; }
	const written = decl as VariableDeclData;
	if (written.declKind != DeclKind.Const) {
		if (!l.entry.compute) {
			fail(n, "'" + (n as IdentifierData).name + "' is a module variable: a shader reads " +
				"only module constants, and a compute entry shares one as workgroup memory");
		}
		l.defineWorkgroup(n, written, key);
		return;
	}
	l.gather(written.initializer, module, [], decl);
	checkName(written.declName, n);
	let c = new ShaderConstant();
	c.name = written.declName;
	const index = l.module.constants.length as int32;
	l.module.constants.push(c);
	l.declare(DeclarationKind.Constant, index);
	c.type = l.valueType(getType(n), n);
	c.value = l.lower(written.initializer);
	l.constants.push({ key: key, index: index });
}

@comptime function defineWorkgroup(
	this l: Lowering,
	n: Node,
	written: VariableDeclData,
	key: string,
): void {
	if (written.initializer != null) {
		fail(n, "workgroup variable '" + (n as IdentifierData).name + "' starts at zero, as " +
			"WGSL's var<workgroup>: drop its initializer");
	}
	checkName(written.declName, n);
	const index = l.module.workgroups.length as int32;
	l.module.workgroups.push(shaderField(written.declName, l.valueType(getType(n), n)));
	l.declare(DeclarationKind.Workgroup, index);
	l.workgroups.push({ key: key, index: index });
}

@comptime function defineFunction(this l: Lowering, callee: Node): void {
	const impl = getImpl(callee);
	const type = getType(callee);
	if (impl == null || impl.kind != NodeKind.FunctionDecl || type == null ||
		type.kind != NodeKind.TypeFunction) {
		fail(callee, "'" + (callee as IdentifierData).name + "' is not a function");
	}
	const helper = impl as FunctionDeclData;
	const module = callee.resolvedSym!.modulePath;
	const key = declKey(module, impl);
	if (l.openKeys.includes(key)) {
		fail(callee, "'" + helper.fnName + "' calls itself, and GLSL has no recursion");
	}
	if (indexOfKey(l.functions, key) >= 0) { return; }
	l.openKeys.push(key);
	l.gather(helper.fnBody, module, [], null);
	l.openKeys.pop();

	const signature = type as TypeFunctionData;
	const params = l.valueParams(signature, callee);
	checkName(helper.fnName, callee);
	let f = new ShaderFunction();
	f.name = helper.fnName;
	const index = l.addFunction(f);
	l.authorFunctions.push({ index: index, site: callee });
	l.functions.push({ key: key, index: index });
	l.scope = new FunctionScope(module, f);
	for (const p of params) {
		checkName(p.name, callee);
		f.params.push(p);
		l.scope.paramNames.push(p.name);
	}
	const outer = l.recording;
	l.recording = index;
	l.inHelper = true;
	f.body = l.lowerBody(helper.fnBody);
	l.inHelper = false;
	l.recording = outer;
	f.result = l.valueType(signature.typExprReturn, callee);
}

@comptime function valueParams(
	this l: Lowering,
	signature: TypeFunctionData,
	callee: Node,
): ShaderField[] {
	let params: ShaderField[] = [];
	for (let i = 0; i < signature.typExprParams.length; i++) {
		const t = signature.typExprParams[i];
		if (l.entry.isInterface(t)) { continue; }
		params.push(shaderField(signature.typExprParamNames[i], l.valueType(t, callee)));
	}
	return params;
}
