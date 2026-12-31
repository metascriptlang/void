// An app's fragment segment on PixelColor (shader2d.ms) linked into each of void2d's programs but
// the blur, in Program2D order, while msc compiles the app: `shader2d(name, segment)` declares
// `const name: Shader2D`, the registered programs a node or a Shader filter step draws with. Each
// program is built by its own function when it is read, as void2dModule builds void2d's: eight
// descriptors held at once in module init overflowed the 1 MB wasm stack (src/host/gpu.wms).
import {
	DeclKind, Node, NodeKind, bindSym, createNodeAt, define, getType, getTypeImpl, sameType,
} from "std/meta";
import { glslIr, glslLinkedIr, glslSegmentIr } from "../shader/emit";
import { shaderBuild } from "../shader/program";
import { cpuShaderModule } from "../shader/program/cpuModule";
import { Texture2d } from "../shader/std";
import { registerShader2d } from "./programs.ms";
import {
	fs,
	plainFs,
	plainVs,
	projectiveFs,
	projectiveVs,
	spriteFs,
	spriteMultiFs,
	spriteMultiPlainFs,
	spriteMultiPlainVs,
	spriteMultiVs,
	spritePlainFs,
	spritePlainVs,
	spriteVs,
	uiFs,
	uiPlainFs,
	uiPlainVs,
	uiVs,
	vs,
} from "./shader2d";

// spriteMulti reads 15 of a stage's 16 textures (shader2d.ms), so a second app texture is refused
// there: a segment whose bindings struct holds two or more Texture2d fields has no spriteMulti
// programs, and the sprite's stand in for them; registerShader2d never reads them.
export macro unlessTwoTextures(segment: Node, multi: Node, standIn: Node): Node {
	const signature = getType(segment);
	const bindings = signature == null || signature.kind != NodeKind.TypeFunction ||
		signature.typExprParams.length < 2 ? null : getTypeImpl(signature.typExprParams[1]);
	let textures = 0;
	if (bindings != null && bindings.kind == NodeKind.TypeObject) {
		for (const t of bindings.typExprFieldTypes) {
			if (sameType(getTypeImpl(t), getTypeImpl(Texture2d))) { textures = textures + 1; }
		}
	}
	return textures >= 2 ? standIn : multi;
}

export macro shader2d(name: Node, segment: Node): Node {
	if (name.kind != NodeKind.Identifier) {
		error("shader2d: the first argument names the shader it declares", name);
	}
	const cpu = define("voidCpu") != "";
	const build = cpu ? bindSym("cpuShaderModule") : bindSym("shaderBuild");
	const ir = bindSym("glslIr");
	const linkedIr = bindSym("glslLinkedIr");
	const segmentIr = bindSym("glslSegmentIr");
	const register = bindSym("registerShader2d");
	const unlessTwo = bindSym("unlessTwoTextures");
	if (build == null || ir == null || linkedIr == null || segmentIr == null || register == null ||
		unlessTwo == null) {
		error("shader2d: a macro or function it expands to is not in scope", name);
	}
	const labels: string[] = [
		"vertex", "sprite", "ui", "spriteMulti", "vertexPlain", "spritePlain", "uiPlain",
		"spriteMultiPlain", "vertexProjective",
	];
	const stages: (Node | null)[] = [
		bindSym("vs"), bindSym("fs"),
		bindSym("spriteVs"), bindSym("spriteFs"),
		bindSym("uiVs"), bindSym("uiFs"),
		bindSym("spriteMultiVs"), bindSym("spriteMultiFs"),
		bindSym("plainVs"), bindSym("plainFs"),
		bindSym("spritePlainVs"), bindSym("spritePlainFs"),
		bindSym("uiPlainVs"), bindSym("uiPlainFs"),
		bindSym("spriteMultiPlainVs"), bindSym("spriteMultiPlainFs"),
		bindSym("projectiveVs"), bindSym("projectiveFs"),
	];
	const modules: Node[] = [];
	for (let k = 0; k < labels.length; k++) {
		let title: Node = createNodeAt(NodeKind.StringLiteral,
			{ value: name.name + "." + labels[k] }, name.location);
		let vertex = stages[k * 2];
		let fragment = stages[k * 2 + 1];
		if (vertex == null || fragment == null) {
			error("shader2d: void2d's " + labels[k] + " stage is not in scope", name);
		}
		if (k == 3 || k == 7) {
			const standIn: Node = createNodeAt(NodeKind.StringLiteral,
				{ value: name.name + "." + labels[k - 2] }, name.location);
			const standInVertex = stages[k * 2 - 4];
			const standInFragment = stages[k * 2 - 3];
			if (standInVertex == null || standInFragment == null) {
				error("shader2d: void2d's " + labels[k - 2] + " stage is not in scope", name);
			}
			title = createNodeAt(NodeKind.CallExpr,
				{ callee: unlessTwo, arguments: [segment, title, standIn] }, name.location);
			vertex = createNodeAt(NodeKind.CallExpr,
				{ callee: unlessTwo, arguments: [segment, vertex, standInVertex] }, name.location);
			fragment = createNodeAt(NodeKind.CallExpr,
				{ callee: unlessTwo, arguments: [segment, fragment, standInFragment] }, name.location);
		}
		const segments: Node = createNodeAt(NodeKind.ArrayLiteral, {
			elements: [createNodeAt(NodeKind.CallExpr, { callee: segmentIr, arguments: [segment] },
				segment.location)],
		}, segment.location);
		const none: Node = createNodeAt(NodeKind.StringLiteral, { value: "" }, name.location);
		const program: Node[] = [
			title,
			createNodeAt(NodeKind.CallExpr, { callee: ir, arguments: [vertex] }, name.location),
			createNodeAt(NodeKind.CallExpr, { callee: linkedIr, arguments: [fragment, vertex] }, name.location),
		];
		const given = program.concat(cpu ? [segments] : [
			none,
			createNodeAt(NodeKind.StringLiteral, { value: "materialModule" }, name.location),
			segments,
			none,
		]);
		modules.push(createNodeAt(NodeKind.ArrowFunction, {
			arrowParams: [],
			arrowParamTypes: [],
			arrowFlags: "",
			arrowReturnType: "",
			arrowDefaults: [],
			arrowBody: createNodeAt(NodeKind.BlockStmt, { statements: [createNodeAt(NodeKind.ReturnStmt, {
				argument: createNodeAt(NodeKind.CallExpr, {
			callee: build,
			arguments: given,
				}, name.location),
			}, name.location)] }, name.location),
		}, name.location));
	}
	return createNodeAt(NodeKind.SpliceMany, {
		spliceNodes: [createNodeAt(NodeKind.VariableDecl, {
			declName: name.name,
			declType: "",
			initializer: createNodeAt(NodeKind.CallExpr, {
				callee: register,
				arguments: [
					createNodeAt(NodeKind.StringLiteral, { value: name.name }, name.location),
					createNodeAt(NodeKind.ArrayLiteral, { elements: modules }, name.location),
				],
			}, name.location),
			declKind: DeclKind.Const,
			nameLocation: name.location,
		}, name.location)],
	}, name.location);
}
