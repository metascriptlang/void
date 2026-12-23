import { ArrayLiteralData, NodeKind, intValue } from "std/meta";
import { ShaderEntry, ShaderFunction, shapeErrors, uniformityErrors } from "../ir";
import { checkName } from "./claims";
import { gather } from "./definitions";
import { declarationCondition } from "./featureGate";
import { addFunction } from "./featureReads";
import { FunctionScope, Lowering } from "./lowering";
import { shaderField } from "./members";
import { fail } from "./refusal";
import { shaderStage } from "./stageEntry";
import { lowerBody } from "./statements";
import { isAuthorStruct } from "./typeNodes";
import { structIndex, valueType } from "./valueTypes";
import { refuseWorkgroupOverflow, zeroedWorkgroups } from "./workgroups";

@comptime function segmentSignature(this l: Lowering, main: ShaderFunction): void {
	const entry = l.entry;
	if (entry.phaseType == null) {
		fail(entry.fn, "segment '" + entry.name +
			"' takes its phase struct as its first parameter");
	}
	checkName(entry.name, entry.fn);
	checkName(entry.phaseName, entry.fn);
	main.params.push(shaderField(entry.phaseName, l.valueType(entry.phaseType, entry.fn)));
	main.result = l.valueType(entry.writtenType ?? entry.phaseType, entry.fn);
	if (entry.carriedType != null) {
		checkName(entry.carriedName, entry.fn);
		main.params.push(shaderField(entry.carriedName,
			l.valueType(entry.carriedType, entry.fn)));
	}
}

@comptime function lowerMain(this l: Lowering): int32 {
	const entry = l.entry;
	l.gather(entry.body, entry.module, [], null);
	let main = new ShaderFunction();
	main.name = entry.name;
	if (entry.segment) { l.segmentSignature(main); }
	const index = l.addFunction(main);
	l.authorFunctions.push({ index: index, site: entry.fn });
	l.scope = new FunctionScope(entry.module, main);
	l.scope.paramNames = main.params.map((p) => p.name);
	l.inHelper = entry.segment;
	main.body = l.lowerBody(entry.body);
	l.inHelper = false;
	if (l.module.workgroups.length > 0) {
		main.body = l.zeroedWorkgroups(main).concat(main.body);
	}
	return index;
}

@comptime function typeStorageElements(this l: Lowering): void {
	for (const held of l.storageElements) {
		const resource = l.module.resources[held.resource];
		if (!l.types.isAuthorStruct(held.type)) {
			fail(held.site, "storage buffer '" + resource.name +
				"' holds no author struct: a storage buffer is one flexible array of structs");
		}
		resource.type.element[0].structIndex = l.structIndex(held.type, held.site);
	}
}

@comptime function refuseFunctionNamedAsStruct(this l: Lowering): void {
	for (const own of l.authorFunctions) {
		const name = l.module.functions[own.index].name;
		if (l.module.structs.some((s) => s.name == name)) {
			fail(own.site, "function '" + name + "' is named as the struct '" + name +
				"'; a struct's name is its hook site's");
		}
	}
}

function gateDeclarations(this l: Lowering, main: int32): void {
	const m = l.module;
	for (let r = 0; r < m.resources.length; r++) {
		m.resources[r].condition = declarationCondition(l.resourceContexts[r]);
	}
	for (let f = 0; f < m.functions.length; f++) {
		if (f != main) { m.functions[f].condition = declarationCondition(l.functionContexts[f]); }
	}
}

@comptime function addEntry(this l: Lowering, main: int32): void {
	let e = new ShaderEntry();
	e.name = l.entry.name;
	e.stage = l.entry.shaderStage();
	e.functionIndex = main;
	const sizes = (l.entry.workgroupSize as ArrayLiteralData).elements;
	for (let a = 0; a < sizes.length; a++) {
		if (sizes[a].kind != NodeKind.NumberLiteral) {
			fail(l.entry.workgroupSize, "a workgroup size is three numbers");
		}
		e.workgroupSize[a] = intValue(sizes[a]) as int32;
	}
	l.module.entries.push(e);
}

export @comptime function lowerEntry(this l: Lowering): void {
	const main = l.lowerMain();
	l.typeStorageElements();
	l.refuseFunctionNamedAsStruct();
	l.gateDeclarations(main);
	if (!l.entry.segment) { l.addEntry(main); }
	const broken = shapeErrors(l.module);
	if (broken.length > 0) {
		fail(l.entry.site, "internal: the lowered module breaks the IR: " + broken[0]);
	}
	const nonUniform = uniformityErrors(l.module);
	if (nonUniform.length > 0) { fail(l.entry.site, nonUniform[0]); }
	if (l.entry.compute) { l.refuseWorkgroupOverflow(main); }
}
