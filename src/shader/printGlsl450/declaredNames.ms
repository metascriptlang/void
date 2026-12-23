import { Builtin, DeclarationKind, ResourceKind, ShaderTypeKind } from "../ir";
import { splitResults } from "../irWalk";
import {
	exchangeSlot,
	glslSplitTypes,
	scalarName,
	splitHelperName,
	splitStructName,
} from "../spelling";
import {
	Names,
	fieldNames,
	nameConstant,
	nameFunction,
	nameLocal,
	nameParam,
	nameStruct,
} from "../names";
import { glslReservedWords } from "./reservedWords";
import { Glsl450, broken, columnName, isTwoRowMatrix, typeName } from "./dialect";

function nameGlobals(this p: Glsl450, names: Names): void {
	const m = p.module;
	for (const r of m.resources) {
		names.globals.push(r.name);
		if (r.kind == ResourceKind.UniformBlock) {
			for (const f of m.structs[r.type.structIndex].members) { names.globals.push(f.name); }
		}
	}
	for (const r of m.resources) {
		if (r.kind != ResourceKind.UniformBlock) { continue; }
		for (const f of m.structs[r.type.structIndex].members) {
			if (!isTwoRowMatrix(f.type)) { continue; }
			for (let c: int32 = 0; c < f.type.columns; c++) {
				const column = columnName(f.name, c);
				if (names.globals.includes(column)) {
					broken("the column " + column + " of uniform member " + f.name +
						" is also the name of a member or resource");
				}
				names.globals.push(column);
			}
		}
	}
	for (let i = 0; i < m.ios.length; i++) {
		const io = m.ios[i];
		if (io.stage == p.entry.stage && io.builtin == Builtin.None) {
			names.globals.push(p.ioNames[i]);
		}
	}
}

function nameHelpers(this p: Glsl450, names: Names): void {
	const m = p.module;
	for (const f of m.functions) {
		for (const l of f.locals) {
			if (l.type.kind != ShaderTypeKind.ExchangeResult) { continue; }
			const slot = exchangeSlot(l.type.scalar);
			if (p.exchangeNames[slot] != "") { continue; }
			const suffix = slot == 0 ? "I32" : "U32";
			const scalar = scalarName(l.type.scalar);
			p.exchangeNames[slot] = nameStruct(names, "AtomicExchange" + suffix);
			p.exchangeMakers[slot] = nameFunction(names, "atomicExchangeResult" + suffix,
				"(" + scalar + ", " + scalar + ")");
		}
	}
	for (const t of splitResults(m, m.functions.map((_f, i) => i as int32))) {
		const argType = glslSplitTypes(t)[0];
		p.splits.push(t);
		p.splitStructs.push(nameStruct(names, splitStructName(t)));
		p.splitHelpers.push(nameFunction(names, splitHelperName(t), "(" + argType + ")"));
	}
}

function nameFunctionParts(this p: Glsl450, names: Names, index: int32): void {
	const f = p.module.functions[index];
	if (index == p.entry.functionIndex) {
		names.params = [];
		names.locals = [];
	} else {
		const types = "(" + f.params.map((a) => p.typeName(a.type)).join(", ") + ")";
		p.functionNames[index] = nameFunction(names, f.name, types);
		p.paramNames[index] = f.params.map((a) => nameParam(names, a.name));
	}
	p.localNames[index] = f.locals.map((l) => nameLocal(names, l.name));
}

export function nameDeclarations(this p: Glsl450): void {
	const m = p.module;
	let names = new Names();
	names.reserved = glslReservedWords();
	names.values = ["main", "fragColor"];
	p.nameGlobals(names);
	p.structNames = m.structs.map((_s) => "");
	p.structFields = m.structs.map((_s) => []);
	p.constantNames = m.constants.map((_c) => "");
	p.workgroupNames = m.workgroups.map((_w) => "");
	p.functionNames = m.functions.map((_f) => "");
	p.paramNames = m.functions.map((_f) => []);
	p.localNames = m.functions.map((_f) => []);
	p.nameHelpers(names);
	for (const d of m.declarations) {
		const i = d.index;
		match (d.kind) {
			DeclarationKind.Struct => {
				p.structNames[i] = nameStruct(names, m.structs[i].name);
				p.structFields[i] = fieldNames(names.reserved,
					m.structs[i].members.map((f) => f.name));
			},
			DeclarationKind.Constant => {
				p.constantNames[i] = nameConstant(names, m.constants[i].name);
			},
			DeclarationKind.Workgroup => {
				p.workgroupNames[i] = nameConstant(names, m.workgroups[i].name);
			},
			DeclarationKind.Function => { p.nameFunctionParts(names, i); },
		}
	}
}
