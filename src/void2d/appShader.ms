// An app's fragment segment on PixelColor (shader2d.ms) linked into each of void2d's programs but
// the blur, in Program2D order, while msc compiles the app: `shader2d(name, segment)` declares
// `const name: Shader2D`, the registered programs a node or a Shader filter step draws with. Each
// program is built by its own function when it is read, as void2dModule builds void2d's: eight
// descriptors held at once in module init overflowed the 1 MB wasm stack (src/host/gpu.wms).
import { DeclKind, Node, NodeKind, bindSym, createNodeAt, getImpl } from "std/meta";
import { glslIr, glslLinkedIr, glslSegmentIr } from "../shader/emit";
import { shaderBuild } from "../shader/program";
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

export macro shader2d(name: Node, segment: Node): Node {
	if (name.kind != NodeKind.Identifier) {
		error("shader2d: the first argument names the shader it declares", name);
	}
	
	const build = bindSym("shaderBuild");
	const ir = bindSym("glslIr");
	const linkedIr = bindSym("glslLinkedIr");
	const segmentIr = bindSym("glslSegmentIr");
	const register = bindSym("registerShader2d");
	if (build == null || ir == null || linkedIr == null || segmentIr == null || register == null) {
		error("shader2d: a macro or function it expands to is not in scope", name);
	}
	// spriteMulti spends 15 of a stage's 16 views (shader2d.ms), so link refuses a second app
	// texture there: a segment whose bindings struct holds two or more Texture2d fields has no
	// spriteMulti programs, and the sprite's stand in for them; registerShader2d never reads them.
	let textures = 0;
	const fn = segment.kind == NodeKind.Identifier ? getImpl(bindSym(segment.name)) : null;
	if (fn != null && fn.kind == NodeKind.FunctionDecl && fn.fnParamTypes.length > 1) {
		const bindings = getImpl(bindSym(fn.fnParamTypes[1]));
		if (bindings != null && bindings.kind == NodeKind.StructDecl) {
			for (const t of bindings.interfaceFieldTypes) {
				if (t == "Texture2d") { textures = textures + 1; }
			}
		}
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
		const stage = textures >= 2 && (k == 3 || k == 7) ? k - 2 : k;
		const vertex = stages[stage * 2];
		const fragment = stages[stage * 2 + 1];
		if (vertex == null || fragment == null) {
			error("shader2d: void2d's " + labels[k] + " stage is not in scope", name);
		}
		modules.push(createNodeAt(NodeKind.ArrowFunction, {
			arrowParams: [],
			arrowParamTypes: [],
			arrowFlags: "",
			arrowReturnType: "",
			arrowDefaults: [],
			arrowBody: createNodeAt(NodeKind.BlockStmt, { statements: [createNodeAt(NodeKind.ReturnStmt, {
				argument: createNodeAt(NodeKind.CallExpr, {
			callee: build,
			arguments: [
				createNodeAt(NodeKind.StringLiteral, { value: name.name + "." + labels[stage] }, name.location),
				createNodeAt(NodeKind.CallExpr, { callee: ir, arguments: [vertex] }, name.location),
				createNodeAt(NodeKind.CallExpr, { callee: linkedIr, arguments: [fragment, vertex] }, name.location),
				createNodeAt(NodeKind.StringLiteral, { value: "" }, name.location),
				createNodeAt(NodeKind.StringLiteral, { value: "materialModule" }, name.location),
				createNodeAt(NodeKind.ArrayLiteral, {
					elements: [createNodeAt(NodeKind.CallExpr, { callee: segmentIr, arguments: [segment] },
						segment.location)],
				}, segment.location),
				createNodeAt(NodeKind.StringLiteral, { value: "" }, name.location),
			],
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
