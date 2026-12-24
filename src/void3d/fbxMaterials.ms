// FBX materials (three.js examples/jsm/loaders/FBXLoader.js:480-760 @61de141) and the names 3ds
// Max, Maya and Arnold give theirs (ufbx.c:19476-19900 of Godot @e7cfa294). A connected texture
// replaces the value it feeds, so a textured colour is white times its factor, as Godot has it
// (modules/fbx/fbx_document.cpp). A texture's transform places the texture on the surface, so the
// coordinates take its inverse (ufbx.c:23353, Blender's import_fbx.py), where three.js applies it
// as is.

import { Wrap } from "../gpu/state";
import { imageFormatOf, ImageFormat } from "../assets/imageTypes";
import { childOf, FbxKind, FbxNode } from "./fbxNodes";
import {
	FbxLink,
	FbxObject,
	FbxScene,
	propertyOf,
	real3Of,
	real3Property,
	realProperty,
	textOfChild,
	wholeProperty,
	writtenProperty,
} from "./fbxScene";
import { poseWith } from "./fbxTransform";
import { EMBEDDED, ModelDocument, ModelMaterial, PLAIN_MATERIAL } from "./modelDocument";
import { UV_AS_WRITTEN, UvPlace } from "./modelMesh";
import { linearColour } from "./objMaterials";
import { NO_TURN, ONE3, placed, Real3, scaled, undone, ZERO3 } from "./modelMath";
import { textOf, writtenPath } from "./modelText";

// A material of the document and how a mesh is laid on it.
export interface FbxSurface {
	material: int32;
	textured: boolean;
	normalMapped: boolean;
	place: UvPlace;
	// The names of the coordinates its textures are drawn by, and of those its occlusion map is.
	set: string;
	occluded: boolean;
	occlusionPlace: UvPlace;
	occlusionSet: string;
}

interface FbxTexture {
	uri: string;
	place: UvPlace;
	set: string;
	clamp: boolean;
}

enum Role {
	Colour,
	Normal,
	Emissive,
	Occlusion,
	Alpha,
	None,
}

// "3dsMax|Parameters|base_color_map", "Maya|TEX_color_map" and "DiffuseColor" by one spelling.
function plainName(property: string): string {
	let name = property.substring((property.lastIndexOf("|") as int32) + 1);
	if (name.startsWith("TEX_")) { name = name.substring(4); }
	name = name.toLowerCase().replaceAll("_", "");
	return name.endsWith("map") ? name.substring(0, (name.length as int32) - 3) : name;
}

function roleOf(property: string): Role {
	const name = plainName(property);
	// 3ds Max's physical material calls its normal map a bump map.
	if (name == "bump" && property.startsWith("3dsMax|")) { return Role.Normal; }
	return match (name) {
		"diffuse" | "diffusecolor" | "basecolor" | "color" => Role.Colour,
		"normal" | "normalcamera" | "norm" => Role.Normal,
		"emissive" | "emissivecolor" | "emission" | "emissioncolor" | "emitcolor" => Role.Emissive,
		"ao" | "ambientocclusion" => Role.Occlusion,
		"transparentcolor" | "transparencyfactor" | "opacity" | "cutout" | "alpha" => Role.Alpha,
		_ => Role.None,
	};
}

// ShaderFX and 3ds Max switch a map off beside it: "Maya|use_color_map", "...|base_color_map_on".
function isOff(material: FbxObject, property: string): boolean {
	const split = (property.lastIndexOf("|") as int32) + 1;
	const name = property.substring(split);
	const switches = [
		property.substring(0, split) +
			"use_" +
			(name.startsWith("TEX_") ? name.substring(4) : name),
		property + "_on",
	];
	for (const by of switches) {
		const written = writtenProperty(material, by);
		if (written !== null && written.values[4].real == 0.0) { return true; }
	}
	return false;
}

function mimeOf(bytes: Readonly<Span<uint8>>): string | null {
	const format = imageFormatOf(bytes);
	if (!format.ok) { return null; }
	return match (format.value) {
		ImageFormat.Png => "image/png",
		ImageFormat.Jpeg => "image/jpeg",
		ImageFormat.Webp => "image/webp",
		_ => null,
	};
}

// Base64 spells a file's first bytes, which name its format.
function mimeOfBase64(text: string): string | null {
	if (text.startsWith("iVBORw0KGgo")) { return "image/png"; }
	if (text.startsWith("/9j/")) { return "image/jpeg"; }
	return text.startsWith("UklGR") ? "image/webp" : null;
}

function unreadImage(name: string): string {
	return `the image "${name}" inside the file, which is no PNG, JPEG or WebP`;
}

// The image inside the file.
function embeddedUri(
	bytes: Readonly<Span<uint8>>,
	node: FbxNode,
	name: string,
	document: ModelDocument,
): string | null {
	const content = childOf(node, "Content");
	if (content === null || content.values.length == 0) { return null; }
	const first = content.values[0];
	if (first.kind == FbxKind.Raw && first.length > 0) {
		const mime = mimeOf(bytes[first.from..first.from + first.length]);
		if (mime === null) {
			document.leaveOut(unreadImage(name));
			return null;
		}
		for (let i = 0; i < (document.embedded.length as int32); i++) {
			if (document.embedded[i].offset == first.from) { return EMBEDDED + `${i}`; }
		}
		document.embedded.push({ offset: first.from, length: first.length, mime: mime });
		return EMBEDDED + `${(document.embedded.length as int32) - 1}`;
	}
	const parts: string[] = [];
	for (const value of content.values) {
		if (value.kind == FbxKind.Text && value.length > 0) {
			parts.push(textOf(bytes, value.from, value.from + value.length));
		}
	}
	if (parts.length == 0) { return null; }
	const text = parts.join("");
	const mime = mimeOfBase64(text);
	if (mime === null) {
		document.leaveOut(unreadImage(name));
		return null;
	}
	return `data:${mime};base64,${text}`;
}

function uriOf(
	bytes: Readonly<Span<uint8>>,
	scene: FbxScene,
	texture: FbxObject,
	document: ModelDocument,
): string | null {
	const holders: FbxObject[] = [];
	for (const link of texture.sources) {
		if (scene.objects[link.object].kind == "Video") {
			holders.push(scene.objects[link.object]);
		}
	}
	holders.push(texture);
	for (const holder of holders) {
		const inside = embeddedUri(bytes, holder.node, holder.name, document);
		if (inside !== null) { return inside; }
	}
	for (const child of ["RelativeFilename", "FileName", "Filename"]) {
		for (const holder of holders) {
			const path = writtenPath(textOfChild(holder.node, child));
			if (path != "") { return path; }
		}
	}
	return null;
}

function placeOf(scene: FbxScene, texture: FbxObject, document: ModelDocument): UvPlace {
	const pose = poseWith(
		{
			order: { first: 0, second: 1, third: 2 },
			before: NO_TURN,
			after: NO_TURN,
			turnOffset: ZERO3,
			turnPivot: real3Property(scene, texture, "TextureRotationPivot", ZERO3),
			scaleOffset: ZERO3,
			scalePivot: real3Property(scene, texture, "TextureScalingPivot", ZERO3),
		},
		real3Property(scene, texture, "Translation", ZERO3),
		real3Property(scene, texture, "Rotation", ZERO3),
		real3Property(scene, texture, "Scaling", ONE3),
	);
	if (wholeProperty(scene, texture, "UVSwap", 0) != 0) {
		document.leaveOut(`the swapped axes of texture "${texture.name}"`);
	}
	const back = undone(placed(pose.position, pose.turn, pose.scale));
	if (back === null) { return UV_AS_WRITTEN; }
	return {
		xx: back.x.x,
		xy: back.y.x,
		yx: back.x.y,
		yy: back.y.y,
		x: back.origin.x,
		y: back.origin.y,
	};
}

function textureOf(
	bytes: Readonly<Span<uint8>>,
	scene: FbxScene,
	material: FbxObject,
	link: FbxLink,
	document: ModelDocument,
): FbxTexture | null {
	let texture = scene.objects[link.object];
	if (texture.kind == "LayeredTexture") {
		const layers: FbxObject[] = [];
		for (const layer of texture.sources) {
			if (scene.objects[layer.object].kind == "Texture") {
				layers.push(scene.objects[layer.object]);
			}
		}
		if (layers.length == 0) { return null; }
		if (layers.length > 1) {
			document.leaveOut(
				`${material.name}: the layers of texture "${texture.name}" past the first`,
			);
		}
		texture = layers[0];
	}
	if (texture.kind != "Texture") { return null; }
	const uri = uriOf(bytes, scene, texture, document);
	if (uri === null) {
		document.leaveOut(
			`${material.name}: ${link.property} from "${texture.name}", which names no image`,
		);
		return null;
	}
	const wrapU = wholeProperty(scene, texture, "WrapModeU", 0);
	const wrapV = wholeProperty(scene, texture, "WrapModeV", 0);
	if (wrapU != wrapV) {
		document.leaveOut(`the wrap of texture "${texture.name}" across v, drawn as across u`);
	}
	const set = propertyOf(scene, texture, "UVSet");
	return {
		uri: uri,
		place: placeOf(scene, texture, document),
		set: set === null ? "" : set.values[4].text,
		clamp: wrapU != 0,
	};
}

// The first of `names` the material itself writes.
function firstWritten(material: FbxObject, names: string[]): FbxNode | null {
	for (const name of names) {
		const written = writtenProperty(material, name);
		if (written !== null) { return written; }
	}
	return null;
}

function realIn(material: FbxObject, names: string[], missing: float64): float64 {
	const written = firstWritten(material, names);
	return written !== null && Number.isFinite(written.values[4].real)
		? written.values[4].real
		: missing;
}

function srgb(colour: Real3): Real3 { return linearColour(colour.x, colour.y, colour.z); }

function colourOf(scene: FbxScene, material: FbxObject): Real3 {
	// These shaders write linear light, where the classic ones write what the screen shows.
	const shader = firstWritten(material, [
		"3dsMax|Parameters|base_color",
		"3dsMax|main|baseColor",
		"3dsMax|main|base_color",
		"Maya|base_color",
		"Maya|baseColor",
	]);
	if (shader !== null) { return real3Of(shader, ONE3); }
	const classic = real3Of(
		writtenProperty(material, "Diffuse"),
		real3Property(scene, material, "DiffuseColor", ONE3),
	);
	return scaled(srgb(classic), realProperty(scene, material, "DiffuseFactor", 1.0));
}

function emissiveOf(scene: FbxScene, material: FbxObject, mapped: boolean): Real3 {
	const shader = firstWritten(material, [
		"3dsMax|Parameters|emit_color",
		"3dsMax|main|emissionColor",
		"3dsMax|main|emit_color",
		"Maya|emissive",
		"Maya|emissionColor",
	]);
	if (shader !== null) {
		const strength = realIn(
			material,
			["3dsMax|Parameters|emission", "Maya|emissive_intensity", "Maya|emission"],
			1.0,
		);
		return scaled(mapped ? ONE3 : real3Of(shader, ZERO3), strength);
	}
	const factor = realProperty(scene, material, "EmissiveFactor", 1.0);
	const written = real3Of(
		writtenProperty(material, "Emissive"),
		real3Property(scene, material, "EmissiveColor", ZERO3),
	);
	return scaled(mapped ? ONE3 : srgb(written), factor);
}

// FBXLoader.js:540: exporters disagree on what a factor of 1 means, so only one between 0 and 1 is
// taken.
function opacityOf(material: FbxObject): float64 {
	const opacity = 1.0 - realIn(material, ["TransparencyFactor"], 0.0);
	if (opacity > 0.0 && opacity < 1.0) { return opacity; }
	return realIn(material, ["Opacity", "Maya|opacity"], 1.0);
}

function roughnessOf(scene: FbxScene, material: FbxObject): float64 {
	const written = realIn(material, [
			"3dsMax|Parameters|roughness",
			"3dsMax|main|roughness",
			"3dsMax|main|Roughness",
			"Maya|roughness",
			"Maya|specularRoughness",
	], -1.0);
	if (written >= 0.0) { return written; }
	if (textOfChild(material.node, "ShadingModel").toLowerCase() == "lambert") { return 1.0; }
	const shininess = realIn(
		material,
		["Shininess", "ShininessExponent"],
		realProperty(scene, material, "ShininessExponent", 0.0),
	);
	return Math.max(1.0 - Math.sqrt(Math.max(shininess, 0.0)) * 0.1, 0.0);
}

function metallicOf(scene: FbxScene, material: FbxObject): float64 {
	// Blender keeps its metalness there (ufbx.c:19816).
	const blender = scene.creator.startsWith("Blender")
		? realIn(material, ["ReflectionFactor"], 0.0)
		: 0.0;
	return realIn(material, [
		"3dsMax|Parameters|metalness", "3dsMax|main|metalness", "Maya|metallic", "Maya|metalness",
	], blender);
}

function isSamePlace(a: FbxTexture, b: FbxTexture): boolean {
	return a.place == b.place && a.set == b.set;
}

export function surfaceOf(
	bytes: Readonly<Span<uint8>>,
	scene: FbxScene,
	material: FbxObject,
	document: ModelDocument,
): FbxSurface {
	let colour: FbxTexture | null = null;
	let normal: FbxTexture | null = null;
	let emissive: FbxTexture | null = null;
	let occlusion: FbxTexture | null = null;
	let alpha: FbxTexture | null = null;
	for (const link of material.sources) {
		if (link.property == "" || isOff(material, link.property)) { continue; }
		const role = roleOf(link.property);
		if (role == Role.None) {
			document.leaveOut(`${material.name}: the texture of ${link.property}`);
			continue;
		}
		const texture = textureOf(bytes, scene, material, link, document);
		if (texture === null) { continue; }
		if (role == Role.Colour) { colour = colour ?? texture; }
		else if (role == Role.Normal) { normal = normal ?? texture; }
		else if (role == Role.Emissive) { emissive = emissive ?? texture; }
		else if (role == Role.Occlusion) { occlusion = occlusion ?? texture; }
		else { alpha = alpha ?? texture; }
	}
	const first = colour ?? emissive ?? normal ?? occlusion;
	const wrap = first !== null && first.clamp ? Wrap.Clamp : Wrap.Repeat;
	if (first !== null) {
		for (const other of [emissive, normal]) {
			if (other !== null && !isSamePlace(other, first)) {
				document.leaveOut(`${material.name}: a texture placed otherwise than its colour's`);
			}
		}
	}
	let look: ModelMaterial = PLAIN_MATERIAL;
	look.name = material.name;
	look.colour =
		colour !== null
			? scaled(ONE3, realProperty(scene, material, "DiffuseFactor", 1.0))
			: colourOf(scene, material);
	look.emissive = emissiveOf(scene, material, emissive !== null);
	look.metallic = metallicOf(scene, material);
	look.roughness = roughnessOf(scene, material);
	look.alpha = Math.max(opacityOf(material), 0.0);
	look.blend = look.alpha < 1.0;
	if (colour !== null) { look.texture = document.texture(colour.uri, wrap); }
	if (normal !== null) { look.normalTexture = document.texture(normal.uri, wrap); }
	if (emissive !== null) { look.emissiveTexture = document.texture(emissive.uri, wrap); }
	if (occlusion !== null && first !== null) {
		look.occlusionTexture = document.texture(occlusion.uri, wrap);
		look.occlusionSet = isSamePlace(occlusion, first) ? 0 : 1;
	}
	if (alpha !== null) {
		if (colour !== null && alpha.uri == colour.uri) {
			look.blend = true;
		} else {
			document.leaveOut(`${material.name}: a transparency texture other than its colour's`);
		}
	}
	return {
		material: document.material(look),
		textured: first !== null,
		normalMapped: normal !== null,
		place: first === null ? UV_AS_WRITTEN : first.place,
		set: first === null ? "" : first.set,
		occluded: look.occlusionSet == 1,
		occlusionPlace: occlusion === null ? UV_AS_WRITTEN : occlusion.place,
		occlusionSet: occlusion === null ? "" : occlusion.set,
	};
}
