import { Node, NodeKind, TypeArrayData, TypeObjectData, getTypeImpl, sameType } from "std/meta";
import {
	Access,
	ResourceKind,
	SampleType,
	SamplerType,
	ScalarKind,
	ShaderResource,
	ShaderStruct,
	ShaderType,
	arrayType,
	samplerType,
	storageTextureType,
	structType,
	texelScalar,
	textureType,
} from "../ir";
import { TextureNode, coreStorageFormats, defaultSample, rowOf } from "./bindingNodes";
import { claim, claimMember } from "./claims";
import { argumentName, argumentNumber, decorator } from "./decorators";
import { Lowering } from "./lowering";
import { blockMemberOf } from "./members";
import { fail } from "./refusal";
import { StageField, fieldsOf } from "./stageEntry";
import { objectFields } from "./typeNodes";

struct Binding {
	field: StageField;
	slot: int32;
	site: Node;
	access: Access | null;
}

@comptime function accessOf(field: StageField): Access | null {
	const d = decorator(field.decorators, "access");
	if (d == null) { return null; }
	return match (argumentName(d)) {
		"read" => Access.Read,
		"write" => Access.Write,
		"read_write" => Access.ReadWrite,
		_ => fail(d, "binding '" + field.name + "': @access is read, write or read_write"),
	};
}

@comptime function bindingOf(this l: Lowering, field: StageField): Binding {
	const numbered = decorator(field.decorators, "binding");
	if (l.entry.segment && numbered != null) {
		fail(numbered, "segment binding '" + field.name + "' carries @binding(n): the linker " +
			"numbers a segment's bindings");
	}
	if (!l.entry.segment && numbered == null) {
		fail(field.site, "binding '" + field.name + "' has no @binding(n)");
	}
	return {
		field: field,
		slot: numbered == null ? -1 : argumentNumber(numbered),
		site: numbered ?? field.site,
		access: accessOf(field),
	};
}

@comptime function addResource(
	this l: Lowering,
	kind: ResourceKind,
	b: Binding,
	type: ShaderType,
): ShaderResource {
	l.claim(b.field.name, b.site);
	let r = new ShaderResource();
	r.kind = kind;
	r.name = b.field.name;
	r.binding = b.slot;
	r.group = kind == ResourceKind.UniformBlock ? 0 : kind == ResourceKind.Sampler ? 2 : 1;
	r.type = type;
	l.module.resources.push(r);
	l.resourceContexts.push([]);
	return r;
}

@comptime function addStorageBuffer(this l: Lowering, b: Binding, element: Node): void {
	const name = b.field.name;
	if (b.access == Access.Write) {
		fail(decorator(b.field.decorators, "access")!, "storage buffer '" + name +
			"' cannot be @access(write): WGSL's storage buffers are read or read_write, and " +
			"write is a storage texture's mode");
	}
	if (b.access == Access.ReadWrite && !l.entry.compute) {
		fail(decorator(b.field.decorators, "access")!, "storage buffer '" + name +
			"' is written only in a compute entry");
	}
	l.storageElements.push({
		resource: l.module.resources.length as int32,
		type: element,
		site: b.site,
	});
	const r = l.addResource(ResourceKind.StorageBuffer, b, arrayType(structType(-1), -1));
	r.access = b.access ?? Access.Read;
}

function channelName(s: ScalarKind): string {
	return s == ScalarKind.F32 ? "f32" : s == ScalarKind.U32 ? "u32" : "i32";
}

@comptime function addStorageTexture(this l: Lowering, b: Binding, texture: TextureNode): void {
	const name = b.field.name;
	if (!l.entry.compute) {
		fail(b.site, "storage texture '" + name + "' is a compute binding");
	}
	const format = decorator(b.field.decorators, "format");
	if (format == null) {
		fail(b.site, "storage texture '" + name + "' has no @format(texel format)");
	}
	const texel = argumentName(format);
	const formats = coreStorageFormats();
	const core = formats.find((f) => f.name == texel);
	if (core == null) {
		fail(format, "storage texture format '" + texel + "' is none of WGSL's core " +
			"storage texel formats: " + formats.map((f) => f.name).join(", "));
	}
	const scalar = texelScalar(core.format);
	if (scalar != texture.texel) {
		fail(format, "storage texture '" + name + "' holds " + channelName(texture.texel) +
			" texels, and @format(" + texel + ") gives " + channelName(scalar) +
			": its type is the StorageTexture of that channel type");
	}
	const mode = b.access ?? Access.Write;
	const r = l.addResource(ResourceKind.StorageTexture, b,
		storageTextureType(core.format, mode, texture.shape));
	r.access = mode;
}

@comptime function sampleTypeOf(d: Node): SampleType {
	return match (argumentName(d)) {
		"float" => SampleType.Float,
		"unfilterable_float" => SampleType.UnfilterableFloat,
		"depth" => SampleType.Depth,
		"sint" => SampleType.Sint,
		"uint" => SampleType.Uint,
		_ => fail(d, "@sampleType is float, unfilterable_float, depth, sint or uint"),
	};
}

@comptime function addTexture(this l: Lowering, b: Binding, texture: TextureNode): void {
	const r = l.addResource(ResourceKind.Texture, b, textureType(texture.shape, texture.texel));
	const written = decorator(b.field.decorators, "sampleType");
	const unnamed = defaultSample(texture);
	r.sampleType = unnamed != SampleType.Float || written == null ? unnamed :
		sampleTypeOf(written);
}

@comptime function samplerTypeOf(d: Node | null): SamplerType {
	if (d == null) { return SamplerType.Filtering; }
	return match (argumentName(d)) {
		"filtering" => SamplerType.Filtering,
		"nonfiltering" => SamplerType.NonFiltering,
		"comparison" => SamplerType.Comparison,
		_ => fail(d, "@samplerType is filtering, nonfiltering or comparison"),
	};
}

@comptime function addSampler(this l: Lowering, b: Binding, kind: SamplerType): void {
	const r = l.addResource(ResourceKind.Sampler, b, samplerType());
	r.samplerType = kind;
}

@comptime function addUniformBlock(this l: Lowering, b: Binding, block: TypeObjectData): void {
	let layout = new ShaderStruct();
	layout.name = block.typExprTypeName;
	for (let k = 0; k < block.typExprFieldNames.length; k++) {
		l.claimMember(block.typExprFieldNames[k], b.slot, b.site);
		const own = blockMemberOf(l.types, block, k as int32);
		if (!own.ok) { fail(b.site, own.error); }
		layout.members.push(own.value);
	}
	l.module.structs.push(layout);
	l.addResource(ResourceKind.UniformBlock, b,
		structType((l.module.structs.length - 1) as int32));
}

@comptime function addBinding(this l: Lowering, b: Binding): void {
	const t = b.field.type;
	const shape = getTypeImpl(t);
	if (shape != null && shape.kind == NodeKind.TypeArray) {
		const array = shape as TypeArrayData;
		if (array.typExprSize < 0) {
			l.addStorageBuffer(b, array.typExprElement);
			return;
		}
	}
	const storage = rowOf(l.bindingNodes.storageTextures, t);
	const texture = rowOf(l.bindingNodes.textures, t);
	if (storage != null) {
		l.addStorageTexture(b, storage);
	} else if (texture != null) {
		l.addTexture(b, texture);
	} else if (sameType(t, l.bindingNodes.sampler)) {
		l.addSampler(b, samplerTypeOf(decorator(b.field.decorators, "samplerType")));
	} else if (sameType(t, l.bindingNodes.comparison)) {
		l.addSampler(b, SamplerType.Comparison);
	} else {
		const block = objectFields(t);
		if (block == null) {
			fail(b.site, "binding '" + b.field.name +
				"' is not a texture, a sampler or a uniform struct");
		}
		l.addUniformBlock(b, block);
	}
}

export @comptime function addBindings(this l: Lowering): void {
	for (const field of l.entry.fieldsOf(l.entry.bindingsType)) {
		l.addBinding(l.bindingOf(field));
	}
}
