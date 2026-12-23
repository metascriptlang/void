import { Access, ResourceKind, SamplerType, ShaderType, ShaderTypeKind } from "../ir";
import { storageElementLayout, uniformBlockLayout } from "../layout";
import { innermost } from "../irWalk";
import { lanes } from "../print/shaderPrinter";
import { recordText } from "../print/allmanPrinter";
import { HlslPrinter } from "./hlslPrinter";

function packedSize(t: ShaderType): int32 {
	return match (t.kind) {
		ShaderTypeKind.Scalar | ShaderTypeKind.Atomic => 4,
		ShaderTypeKind.Vector => 4 * t.rows,
		ShaderTypeKind.Matrix => 4 * t.rows * t.columns,
		ShaderTypeKind.Array => t.length * packedSize(t.element[0]),
		ShaderTypeKind.Void | ShaderTypeKind.RuntimeArray | ShaderTypeKind.Struct |
			ShaderTypeKind.Texture | ShaderTypeKind.Sampler | ShaderTypeKind.StorageTexture |
			ShaderTypeKind.ExchangeResult | ShaderTypeKind.ModfResult |
			ShaderTypeKind.FrexpResult => -1,
	};
}

function std430Stride(t: ShaderType): int32 {
	const rows = t.kind == ShaderTypeKind.Matrix || t.kind == ShaderTypeKind.Vector ? t.rows : 1;
	const columns = t.kind == ShaderTypeKind.Matrix ? t.columns : 1;
	const column = rows == 3 ? 16 : 4 * rows;
	return t.kind == ShaderTypeKind.Matrix ? column * columns : column;
}

function storageStructText(this p: HlslPrinter, structIndex: int32, resource: int32): string {
	const s = p.module.structs[structIndex];
	const layout = storageElementLayout(p.module, resource);
	if (!layout.ok) { return p.fail(layout.error); }
	let names = p.fieldNames[structIndex].map((n) => n);
	let members: string[] = [];
	let end = 0;
	const pad = (to: int32) => {
		while (end < to) {
			members.push("uint " + p.claim(names, "_pad"));
			end += 4;
		}
	};
	for (let i = 0; i < s.members.length; i++) {
		const t = s.members[i].type;
		const own = innermost(t);
		const owner = "storage element '" + s.name + "' member '" + s.members[i].name + "'";
		if (own.kind == ShaderTypeKind.Struct) { return p.fail(owner + " nests a struct"); }
		const loose = own.kind == ShaderTypeKind.Matrix && own.rows == 3 ||
			t.kind == ShaderTypeKind.Array && std430Stride(own) != packedSize(own);
		if (loose) {
			return p.fail(owner + " has a std430 stride a structured buffer does not pack");
		}
		const size = packedSize(t);
		if (size < 0) { return p.fail(owner + " is a " + own.kind.toString() + " with no size"); }
		pad(layout.value.offsets[i]);
		members.push(p.declaration(t, p.fieldNames[structIndex][i]));
		end += size;
	}
	pad(layout.value.size);
	return recordText(p.structNames[structIndex], members) + "\n";
}

export function structDeclaration(this p: HlslPrinter, structIndex: int32): string {
	const resources = p.module.resources;
	for (let i = 0; i < resources.length; i++) {
		if (resources[i].kind == ResourceKind.StorageBuffer && p.resourceNames[i] != "" &&
			resources[i].type.element[0].structIndex == structIndex) {
			return p.storageStructText(structIndex, i as int32);
		}
	}
	return p.structText(structIndex);
}

function registerOf(this p: HlslPrinter, index: int32): string {
	const r = p.module.resources[index];
	const found = p.slots.filter((s) => s.resource == index && s.texture < 0);
	if (found.length == 0 || found[0].nativeSlot < 0) {
		return p.fail("resource '" + r.name + "' has no HLSL slot");
	}
	const space = match (r.kind) {
		ResourceKind.UniformBlock => "b",
		ResourceKind.Sampler => "s",
		ResourceKind.Texture => "t",
		ResourceKind.StorageBuffer => r.access == Access.Read ? "t" : "u",
		ResourceKind.StorageTexture => "u",
	};
	return "register(" + space + String(found[0].nativeSlot) + ")";
}

function packOffset(offset: int32): string {
	const lane = (offset % 16) / 4;
	return " : packoffset(c" + String(offset / 16) + (lane == 0 ? "" : "." + lanes(lane, 1)) + ")";
}

function blockText(this p: HlslPrinter, index: int32, at: string): string {
	const layout = uniformBlockLayout(p.module, index);
	if (!layout.ok) { return p.fail(layout.error); }
	const members = p.module.structs[p.module.resources[index].type.structIndex].members;
	let text = "cbuffer " + p.resourceNames[index] + " : " + at + "\n{\n";
	for (let i = 0; i < members.length; i++) {
		const offset = layout.value.offsets[i];
		const columns = p.memberColumns[index][i];
		for (let c = 0; c < columns.length; c++) {
			text += "    float2 " + columns[c] + packOffset(offset + 8 * c) + ";\n";
		}
		if (columns.length == 0) {
			text += "    " + p.declaration(members[i].type, p.memberNames[index][i]) +
				packOffset(offset) + ";\n";
		}
	}
	return text + "};\n\n";
}

export function resourceDeclaration(this p: HlslPrinter, index: int32): string {
	const r = p.module.resources[index];
	const at = p.registerOf(index);
	if (r.kind == ResourceKind.UniformBlock) { return p.blockText(index, at); }
	const type = match (r.kind) {
		ResourceKind.Texture | ResourceKind.StorageTexture => p.typeName(r.type),
		ResourceKind.Sampler => r.samplerType == SamplerType.Comparison ?
			"SamplerComparisonState" : "SamplerState",
		ResourceKind.StorageBuffer => p.bufferType(index),
		_ => p.fail("internal: a " + r.kind.toString() + " declared as one name"),
	};
	return type + " " + p.resourceNames[index] + " : " + at + ";\n";
}
