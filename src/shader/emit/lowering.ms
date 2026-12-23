import { Node } from "std/meta";
import {
	DeclarationKind,
	FeatureCondition,
	ShaderDeclaration,
	ShaderExpr,
	ShaderFunction,
	ShaderModule,
} from "../ir";
import { BindingNodes } from "./bindingNodes";
import { StageEntry } from "./stageEntry";
import { ShaderTypeNodes } from "./typeNodes";

export struct Keyed {
	key: string;
	index: int32;
}

export function indexOfKey(list: Keyed[], key: string): int32 {
	const found = list.find((k) => k.key == key);
	return found == null ? -1 : found.index;
}

export enum ReadKind {
	Resource,
	Io,
	Function,
}

export enum BreakOwner {
	Loop,
	Switch,
	Match,
}

export struct Read {
	kind: ReadKind;
	index: int32;
	gates: FeatureCondition[];
	site: Node;
}

export struct ConstLocal {
	index: int32;
	value: ShaderExpr;
}

export struct StructNode {
	type: Node;
	index: int32;
}

export struct StorageElement {
	resource: int32;
	type: Node;
	site: Node;
}

export struct AuthorFunction {
	index: int32;
	site: Node;
}

export class FunctionScope {
	module: string;
	current: ShaderFunction;
	paramNames: string[] = [];
	localIndices: Keyed[] = [];
	constLocals: ConstLocal[] = [];

	constructor(module: string, current: ShaderFunction) {
		this.module = module;
		this.current = current;
	}
}

export class Lowering {
	types: ShaderTypeNodes;
	bindingNodes: BindingNodes;
	entry: StageEntry;
	module: ShaderModule = new ShaderModule();

	features: FeatureCondition[] = [];
	resourceContexts: FeatureCondition[][][] = [];
	functionContexts: FeatureCondition[][][] = [];
	helperReads: Read[][] = [];
	recording: int32 = -1;

	globals: string[] = [];
	blockMembers: Keyed[] = [];
	attributeNames: string[] = [];
	inputIos: Keyed[] = [];
	outputIos: Keyed[] = [];
	storageElements: StorageElement[] = [];
	structNodes: StructNode[] = [];

	functions: Keyed[] = [];
	openKeys: string[] = [];
	constants: Keyed[] = [];
	workgroups: Keyed[] = [];
	authorFunctions: AuthorFunction[] = [];
	hookKey: string;
	hookedStructs: int32[] = [];

	scope: FunctionScope = new FunctionScope("", new ShaderFunction());
	inHelper: boolean = false;
	locals: string[] = [];
	breakOwners: BreakOwner[] = [];
	uniformLoadSite: Node | null = null;

	constructor(
		types: ShaderTypeNodes,
		bindingNodes: BindingNodes,
		entry: StageEntry,
		hookKey: string,
	) {
		this.types = types;
		this.bindingNodes = bindingNodes;
		this.entry = entry;
		this.hookKey = hookKey;
	}
}

export function declare(this l: Lowering, kind: DeclarationKind, index: int32): void {
	let d = new ShaderDeclaration();
	d.kind = kind;
	d.index = index;
	l.module.declarations.push(d);
}
