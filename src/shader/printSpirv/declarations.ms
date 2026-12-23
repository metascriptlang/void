import {
	Access,
	Builtin,
	Interpolation,
	IoDirection,
	ResourceKind,
	Sampling,
	ScalarKind,
	ShaderIo,
	ShaderStage,
	ShaderType,
	ShaderTypeKind,
	sameShaderType,
} from "../ir";
import { BindingSlot, StructLayout, storageElementLayout, uniformBlockLayout } from "../layout";
import { builtinType, ioLocation } from "../irWalk";
import { Reads } from "../specialize";
import { Capability, Decoration, Op, StorageClass } from "./instructions";
import {
	Spirv,
	cached,
	declared,
	decorate,
	fail,
	fresh,
	memberDecorate,
	name,
	need,
	remember,
	scalarTypeId,
	variable,
} from "./spirv";
import { STD140, STD430, arrayTypeId, typeId, workgroupTypeId } from "./types";
import { isNumeric } from "./constants";
import { turnsRead } from "./places";

function laidOut(this p: Spirv, index: int32, rule: int32, layout: StructLayout): void {
	const held = p.structRules[index];
	if (held != 0 && held != rule) {
		p.fail("struct '" + p.module.structs[index].name + "' is laid out as both std140 " +
			"and std430");
		return;
	}
	p.structRules[index] = rule;
	p.structOffsets[index] = layout.offsets;
	p.structSizes[index] = layout.size;
}

export function layouts(this p: Spirv, reads: Reads): void {
	const m = p.module;
	for (const index of reads.resources) {
		const r = m.resources[index];
		if (r.kind == ResourceKind.UniformBlock) {
			const layout = uniformBlockLayout(m, index);
			if (!layout.ok) {
				p.fail(layout.error);
				return;
			}
			p.laidOut(r.type.structIndex, STD140, layout.value);
		}
		if (r.kind == ResourceKind.StorageBuffer) {
			const layout = storageElementLayout(m, index);
			if (!layout.ok) {
				p.fail(layout.error);
				return;
			}
			const element = r.type.element[0].structIndex;
			for (const f of m.structs[element].members) {
				if (f.type.kind == ShaderTypeKind.Struct || f.type.kind == ShaderTypeKind.Array) {
					p.fail("storage buffer '" + r.name + "': member '" + f.name + "' is a " +
						f.type.kind.toString() + "; a struct or array in a storage element is " +
						"not printed yet");
					return;
				}
			}
			p.laidOut(element, STD430, layout.value);
		}
	}
}

function builtinWord(b: Builtin, stage: ShaderStage): int32 {
	return match (b) {
		Builtin.None => -1,
		Builtin.VertexIndex => 42,
		Builtin.InstanceIndex => 43,
		Builtin.Position => stage == ShaderStage.Fragment ? 15 : 0,
		Builtin.FrontFacing => 17,
		Builtin.FragDepth => 22,
		Builtin.LocalInvocationId => 27,
		Builtin.LocalInvocationIndex => 29,
		Builtin.GlobalInvocationId => 28,
		Builtin.WorkgroupId => 26,
		Builtin.NumWorkgroups => 24,
		Builtin.SampleIndex => 18,
		Builtin.SampleMask => 20,
		Builtin.PrimitiveIndex => 7,
	};
}

function typeText(t: ShaderType): string {
	const s = match (t.scalar) {
		ScalarKind.F32 => "f32",
		ScalarKind.I32 => "i32",
		ScalarKind.U32 => "u32",
		ScalarKind.Bool => "bool",
	};
	if (t.kind == ShaderTypeKind.Scalar) { return s; }
	if (t.kind == ShaderTypeKind.Vector) { return "vec" + String(t.rows) + "<" + s + ">"; }
	return t.kind.toString();
}

function decorateBuiltin(this p: Spirv, io: ShaderIo, id: int32): void {
	p.decorate(id, Decoration.BuiltIn, [builtinWord(io.builtin, io.stage)]);
	if (io.builtin == Builtin.SampleIndex) { p.need(Capability.SampleRateShading); }
	if (io.builtin == Builtin.PrimitiveIndex) { p.need(Capability.Geometry); }
	if (io.builtin == Builtin.FragDepth) { p.depthReplacing = true; }
	const integral = isNumeric(io.type) && io.type.scalar != ScalarKind.F32;
	if (io.direction == IoDirection.In && io.stage == ShaderStage.Fragment && integral) {
		p.decorate(id, Decoration.Flat, []);
	}
}

function decorateVarying(this p: Spirv, io: ShaderIo, id: int32): void {
	if (io.interpolation == Interpolation.Flat) { p.decorate(id, Decoration.Flat, []); }
	if (io.interpolation == Interpolation.Linear) { p.decorate(id, Decoration.NoPerspective, []); }
	if (io.sampling == Sampling.Centroid) { p.decorate(id, Decoration.Centroid, []); }
	if (io.sampling == Sampling.Sample) {
		p.decorate(id, Decoration.Sample, []);
		p.need(Capability.SampleRateShading);
	}
}

export function declareIos(this p: Spirv): int32[] {
	const m = p.module;
	let interfaces: int32[] = [];
	let ordinals = [0, 0];
	for (let i: int32 = 0; i < m.ios.length; i++) {
		const io = m.ios[i];
		if (io.stage != p.stage) { continue; }
		const input = io.direction == IoDirection.In;
		if (io.builtin != Builtin.None && !sameShaderType(io.type, builtinType(io.builtin))) {
			p.fail("io '" + io.name + "' is " + typeText(io.type) + "; BuiltIn " +
				io.builtin.toString() + " is " + typeText(builtinType(io.builtin)));
			return interfaces;
		}
		const type = io.builtin == Builtin.SampleMask ?
			p.arrayTypeId(p.scalarTypeId(ScalarKind.U32), 1, 0) : p.typeId(io.type);
		const id = p.fresh();
		p.variable(p.globals, id, input ? StorageClass.Input : StorageClass.Output, type, false);
		p.name(id, io.name);
		p.ioVars[i] = id;
		interfaces.push(id);
		if (turnsRead(io)) {
			p.rawPosition = id;
			p.ioVars[i] = p.fresh();
			p.variable(p.globals, p.ioVars[i], StorageClass.Private, type, false);
			p.name(p.ioVars[i], io.name + "Upright");
		}
		if (io.builtin != Builtin.None) {
			p.decorateBuiltin(io, id);
			continue;
		}
		const side = input ? 0 : 1;
		p.decorate(id, Decoration.Location, [ioLocation(io, ordinals[side])]);
		ordinals[side] += 1;
		const varying = io.stage == ShaderStage.Vertex && !input ||
			io.stage == ShaderStage.Fragment && input;
		if (varying) { p.decorateVarying(io, id); }
	}
	return interfaces;
}

export function declareResource(this p: Spirv, index: int32, slot: BindingSlot): void {
	const r = p.module.resources[index];
	let type = 0;
	let storage = StorageClass.UniformConstant;
	match (r.kind) {
		ResourceKind.UniformBlock => {
			type = p.typeId(r.type);
			storage = StorageClass.Uniform;
			const key = "B" + String(type);
			if (p.cached(key) == 0) {
				p.remember(key, type);
				p.decorate(type, Decoration.Block, []);
			}
		},
		ResourceKind.StorageBuffer => {
			const array = p.typeId(r.type);
			const key = "w" + String(array);
			const made = p.cached(key) == 0;
			type = p.declared(key, Op.TypeStruct, [array]);
			if (made) {
				p.decorate(type, Decoration.Block, []);
				p.memberDecorate(type, 0, Decoration.Offset, [0]);
			}
			storage = StorageClass.StorageBuffer;
		},
		ResourceKind.Texture | ResourceKind.Sampler | ResourceKind.StorageTexture => {
			type = p.typeId(r.type);
		},
	}
	const id = p.fresh();
	p.variable(p.globals, id, storage, type, false);
	p.name(id, r.name);
	p.decorate(id, Decoration.DescriptorSet, [slot.group]);
	p.decorate(id, Decoration.Binding, [slot.binding]);
	if (r.kind == ResourceKind.StorageBuffer && r.access == Access.Read) {
		p.decorate(id, Decoration.NonWritable, []);
	}
	if (r.kind == ResourceKind.StorageTexture && r.type.access == Access.Write) {
		p.decorate(id, Decoration.NonReadable, []);
	}
	if (r.kind == ResourceKind.StorageTexture && r.type.access == Access.Read) {
		p.decorate(id, Decoration.NonWritable, []);
	}
	p.resourceVars[index] = id;
}

export function declareWorkgroups(this p: Spirv, reads: Reads): void {
	for (const w of reads.workgroups) {
		const v = p.module.workgroups[w];
		const id = p.fresh();
		p.variable(p.globals, id, StorageClass.Workgroup, p.workgroupTypeId(v.type), false);
		p.name(id, v.name);
		p.workgroupVars[w] = id;
	}
}

export function declarePrivates(this p: Spirv, reads: Reads): void {
	for (const index of reads.privates) {
		const v = p.module.privates[index];
		const type = p.typeId(v.type);
		const id = p.fresh();
		p.variable(p.globals, id, StorageClass.Private, type, true);
		p.name(id, v.name);
		p.privateVars[index] = id;
	}
}
