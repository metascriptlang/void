// The objects of an FBX, how they are connected and what their properties hold (ufbx.c
// ufbxi_read_objects, ufbxi_read_connections and the templates of ufbxi_read_definitions, of Godot
// @e7cfa294): a property an object leaves out has its class's default, which three.js does not
// read.

import {
	childOf,
	FbxKind,
	FbxNode,
	FbxTree,
	FbxValue,
	readFbxTree,
	realsOf,
	wholesOf,
} from "./fbxNodes";
import { Real3, real3 } from "./modelMath";

// `property` is what the connection feeds, "" for the object as a whole.
export struct FbxLink {
	object: int32;
	property: string;
}

export interface FbxObject {
	id: int64;
	// Geometry, Model, Material, ...
	kind: string;
	name: string;
	subtype: string;
	node: FbxNode;
	// What is connected to it, and what it is connected to, in the file's order.
	sources: FbxLink[];
	owners: FbxLink[];
}

export interface FbxScene {
	version: int32;
	// The first is the scene's root, which no node of the file describes.
	objects: FbxObject[];
	settings: FbxNode;
	templates: Map<string, FbxNode>;
	ticksPerSecond: float64;
	ascii: boolean;
	creator: string;
}

export const ROOT: int32 = 0;

const PROPERTIES = "Properties70";
const OLD_TICKS: float64 = 46186158000.0;
const NEW_TICKS: float64 = 141120000.0;

function emptyNode(): FbxNode { return { name: "", values: [], children: [] }; }

export function valueAt(node: FbxNode, index: int32): FbxValue | null {
	return index < (node.values.length as int32) ? node.values[index] : null;
}

export function textOfChild(node: FbxNode, name: string): string {
	const child = childOf(node, name);
	return child === null ? "" : valueAt(child, 0)?.text ?? "";
}

export function wholeOfChild(node: FbxNode, name: string, missing: int64): int64 {
	const child = childOf(node, name);
	return child === null ? missing : valueAt(child, 0)?.whole ?? missing;
}

// "Model::Cube" in ASCII, where the binary form's class was cut off with the text.
function objectName(text: string, ascii: boolean): string {
	const split = text.indexOf("::") as int32;
	return ascii && split >= 0 ? text.substring(split + 2) : text;
}

export function readFbxScene(bytes: Readonly<Span<uint8>>): Result<FbxScene, string> {
	const tree = try readFbxTree(bytes);
	const scene: FbxScene = {
		version: tree.version,
		settings: emptyNode(),
		templates: new Map<string, FbxNode>(),
		ticksPerSecond: ticksOf(tree),
		ascii: tree.ascii,
		creator: "",
		objects: [
			{
				id: 0,
				kind: "Root",
				name: "",
				subtype: "",
				node: emptyNode(),
				sources: [],
				owners: [],
			},
		],
	};
	const byId = new Map<int64, int32>();
	byId.set(0, ROOT);
	for (const section of tree.nodes) {
		if (section.name == "GlobalSettings") {
			scene.settings = section;
		} else if (section.name == "Definitions") {
			readTemplates(scene, section);
		} else if (section.name == "FBXHeaderExtension") {
			scene.creator = textOfChild(section, "Creator");
		} else if (section.name == "Objects") {
			readObjects(scene, section, byId, tree.ascii);
		}
	}
	for (const section of tree.nodes) {
		if (section.name == "Connections") { connect(scene, section, byId); }
	}
	if (scene.objects.length == 1) { return Result.err("it holds no objects"); }
	return Result.ok(scene);
}

// ufbx.c ufbxi_read_header_extension: the time unit changed with FBX 8, or where TCDefinition says.
function ticksOf(tree: FbxTree): float64 {
	let ticks = tree.version < 8000 ? OLD_TICKS : NEW_TICKS;
	for (const node of tree.nodes) {
		if (node.name != "FBXHeaderExtension" || wholeOfChild(node, "FBXHeaderVersion", 0) < 1004) {
			continue;
		}
		const flags = childOf(node, "OtherFlags");
		if (flags === null || childOf(flags, "TCDefinition") === null) { continue; }
		ticks = wholeOfChild(flags, "TCDefinition", 0) == 127 ? OLD_TICKS : NEW_TICKS;
	}
	return ticks;
}

function readTemplates(scene: FbxScene, section: FbxNode): void {
	for (const child of section.children) {
		const template = childOf(child, "PropertyTemplate");
		const kind = valueAt(child, 0);
		if (template !== null && kind !== null) { scene.templates.set(kind.text, template); }
	}
}

function readObjects(
	scene: FbxScene,
	section: FbxNode,
	byId: Map<int64, int32>,
	ascii: boolean,
): void {
	for (const node of section.children) {
		const id = valueAt(node, 0);
		if (id === null || id.kind != FbxKind.Whole || byId.has(id.whole)) { continue; }
		byId.set(id.whole, scene.objects.length as int32);
		scene.objects.push({
			id: id.whole, kind: node.name, name: objectName(valueAt(node, 1)?.text ?? "", ascii),
			subtype: valueAt(node, 2)?.text ?? "", node: node, sources: [], owners: [],
		});
	}
}

function connect(scene: FbxScene, section: FbxNode, byId: Map<int64, int32>): void {
	for (const node of section.children) {
		const how = valueAt(node, 0)?.text ?? "";
		if (how != "OO" && how != "OP") { continue; }
		const from = byId.get(valueAt(node, 1)?.whole ?? 0) ?? ROOT;
		const to = byId.get(valueAt(node, 2)?.whole ?? -1) ?? -1;
		if (from == ROOT || to < 0 || from == to) { continue; }
		const property = how == "OP" ? valueAt(node, 3)?.text ?? "" : "";
		scene.objects[to].sources.push({ object: from, property: property });
		scene.objects[from].owners.push({ object: to, property: property });
	}
}

function propertyIn(node: FbxNode, name: string): FbxNode | null {
	const properties = childOf(node, PROPERTIES);
	if (properties === null) { return null; }
	for (const property of properties.children) {
		if (property.values.length > 4 && property.values[0].text == name) { return property; }
	}
	return null;
}

// The object's own property, or its class's default.
export function propertyOf(scene: FbxScene, object: FbxObject, name: string): FbxNode | null {
	const own = propertyIn(object.node, name);
	if (own !== null) { return own; }
	const template = scene.templates.get(object.kind);
	return template === null ? null : propertyIn(template, name);
}

export function writtenProperty(object: FbxObject, name: string): FbxNode | null {
	return propertyIn(object.node, name);
}

export function realProperty(
	scene: FbxScene,
	object: FbxObject,
	name: string,
	missing: float64,
): float64 {
	const property = propertyOf(scene, object, name);
	return property === null ? missing : finite(property.values[4].real, missing);
}

export function wholeProperty(
	scene: FbxScene,
	object: FbxObject,
	name: string,
	missing: int64,
): int64 {
	const property = propertyOf(scene, object, name);
	return property === null ? missing : property.values[4].whole;
}

export function real3Property(
	scene: FbxScene,
	object: FbxObject,
	name: string,
	missing: Real3,
): Real3 {
	return real3Of(propertyOf(scene, object, name), missing);
}

export function real3Of(property: FbxNode | null, missing: Real3): Real3 {
	if (property === null || property.values.length < 7) { return missing; }
	return real3(
		finite(property.values[4].real, missing.x), finite(property.values[5].real, missing.y),
		finite(property.values[6].real, missing.z),
	);
}

function finite(value: float64, missing: float64): float64 {
	return Number.isFinite(value) ? value : missing;
}

export function settingOf(scene: FbxScene, name: string, missing: int64): int64 {
	return propertyIn(scene.settings, name)?.values[4].whole ?? missing;
}

export function realSettingOf(scene: FbxScene, name: string, missing: float64): float64 {
	return finite(propertyIn(scene.settings, name)?.values[4].real ?? missing, missing);
}

// The numbers of the child `name`, none when the node has no such child.
export function realsIn(
	bytes: Readonly<Span<uint8>>,
	node: FbxNode,
	name: string,
): Result<Vec<float64>, string> {
	const child = childOf(node, name);
	if (child === null || child.values.length == 0) { return Result.ok([]); }
	if (child.values[0].kind == FbxKind.Array) { return realsOf(bytes, child.values[0]); }
	let out: Vec<float64> = [];
	for (const value of child.values) { out.push(value.real); }
	return Result.ok(move out);
}

export function wholesIn(
	bytes: Readonly<Span<uint8>>,
	node: FbxNode,
	name: string,
): Result<Vec<int64>, string> {
	const child = childOf(node, name);
	if (child === null || child.values.length == 0) { return Result.ok([]); }
	if (child.values[0].kind == FbxKind.Array) { return wholesOf(bytes, child.values[0]); }
	let out: Vec<int64> = [];
	for (const value of child.values) { out.push(value.whole); }
	return Result.ok(move out);
}
