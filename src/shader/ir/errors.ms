import {
	Access,
	ShaderType,
	ShaderTypeKind,
	TextureShape,
	isIntegral,
	isPredeclaredResult,
	sameShaderType,
} from "./shaderType";
import { sameCondition } from "./condition";
import {
	Builtin,
	DeclarationKind,
	Interpolation,
	IoDirection,
	ResourceKind,
	Sampling,
	ShaderEntry,
	ShaderIo,
	ShaderModule,
	ShaderStage,
} from "./module";
import { Checker, conditionErrors, holdsAtomic, holdsBool, inRange, noted } from "./checker";
import { constantErrors, stmtErrors } from "./bodyErrors";
import { uniformityErrors } from "./uniformity";

function builtinStages(b: Builtin, direction: IoDirection): ShaderStage[] {
	if (direction == IoDirection.Out) {
		return match (b) {
			Builtin.Position => [ShaderStage.Vertex],
			Builtin.FragDepth | Builtin.SampleMask => [ShaderStage.Fragment],
			Builtin.None | Builtin.VertexIndex | Builtin.InstanceIndex | Builtin.FrontFacing |
				Builtin.LocalInvocationId | Builtin.LocalInvocationIndex |
				Builtin.GlobalInvocationId | Builtin.WorkgroupId | Builtin.NumWorkgroups |
				Builtin.SampleIndex | Builtin.PrimitiveIndex => [],
		};
	}
	return match (b) {
		Builtin.VertexIndex | Builtin.InstanceIndex => [ShaderStage.Vertex],
		Builtin.Position | Builtin.FrontFacing | Builtin.SampleIndex | Builtin.SampleMask |
			Builtin.PrimitiveIndex => [ShaderStage.Fragment],
		Builtin.None | Builtin.FragDepth => [],
		Builtin.LocalInvocationId | Builtin.LocalInvocationIndex | Builtin.GlobalInvocationId |
			Builtin.WorkgroupId | Builtin.NumWorkgroups => [ShaderStage.Compute],
	};
}

function isBlockMember(t: ShaderType): boolean {
	const own = t.kind == ShaderTypeKind.Array ? t.element[0] : t;
	return own.kind == ShaderTypeKind.Scalar || own.kind == ShaderTypeKind.Vector ||
		own.kind == ShaderTypeKind.Matrix;
}

function isWorkgroupType(t: ShaderType): boolean {
	const own = t.kind == ShaderTypeKind.Array && t.length > 0 ? t.element[0] : t;
	return own.kind == ShaderTypeKind.Scalar || own.kind == ShaderTypeKind.Vector ||
		own.kind == ShaderTypeKind.Atomic;
}

const RUNTIME_ARRAY = "is a runtime array, which only a storage buffer is";

function holdsRuntimeArray(t: ShaderType): boolean {
	return t.kind == ShaderTypeKind.RuntimeArray || t.element.some((e) => holdsRuntimeArray(e));
}

function stageOnlyErrors(c: Checker, e: ShaderEntry, owner: string): void {
	let reached = [e.functionIndex];
	for (let k = 0; k < reached.length; k++) {
		for (const callee of c.callees[reached[k]]) {
			if (!reached.includes(callee)) { reached.push(callee); }
		}
	}
	let refused: string[] = [];
	for (const i of reached) {
		if (e.stage != ShaderStage.Fragment) {
			for (const what of c.fragmentOnly[i]) {
				noted(refused, what + " outside a fragment entry");
			}
		}
		if (e.stage != ShaderStage.Compute) {
			for (const what of c.computeOnly[i]) {
				noted(refused, what + " outside a compute entry");
			}
		}
	}
	for (const message of refused) { c.errors.push(owner + ": " + message); }
}

function reaches(callees: int32[][], start: int32, target: int32, seen: int32[]): boolean {
	if (seen.includes(start)) { return false; }
	seen.push(start);
	for (const next of callees[start]) {
		if (next == target || reaches(callees, next, target, seen)) { return true; }
	}
	return false;
}

function varyings(m: ShaderModule, stage: ShaderStage, direction: IoDirection): ShaderIo[] {
	return m.ios.filter((io) => io.stage == stage && io.direction == direction &&
		io.builtin == Builtin.None);
}

export function irErrors(m: ShaderModule): string[] {
	const shape = shapeErrors(m);
	return shape.length > 0 ? shape : uniformityErrors(m);
}

export function shapeErrors(m: ShaderModule): string[] {
	let c = new Checker();
	c.module = m;
	for (let i = 0; i < m.resources.length; i++) {
		const r = m.resources[i];
		const owner = "resource '" + r.name + "'";
		conditionErrors(c, r.condition, owner);
		if (r.binding < 0 && m.entries.length > 0) {
			c.errors.push(owner + ": an entry's binding is numbered; only a segment's waits " +
				"for the linker");
		}
		for (let j = 0; j < i; j++) {
			const other = m.resources[j];
			const alternatives = r.kind == other.kind;
			if (r.binding >= 0 && other.group == r.group && other.binding == r.binding &&
				!alternatives) {
				c.errors.push(owner + ": binding " + String(r.binding) + " is also '" +
					other.name + "'");
			}
		}
		const shapeHolds = match (r.kind) {
			ResourceKind.UniformBlock => r.type.kind == ShaderTypeKind.Struct &&
				r.type.structIndex >= 0 && r.type.structIndex < m.structs.length &&
				!m.structs[r.type.structIndex].members.some((f) => !isBlockMember(f.type)),
			ResourceKind.Texture => r.type.kind == ShaderTypeKind.Texture,
			ResourceKind.Sampler => r.type.kind == ShaderTypeKind.Sampler,
			ResourceKind.StorageBuffer => r.type.kind == ShaderTypeKind.RuntimeArray &&
				r.type.element[0].kind == ShaderTypeKind.Struct,
			ResourceKind.StorageTexture => r.type.kind == ShaderTypeKind.StorageTexture,
		};
		if (!shapeHolds) {
			c.errors.push(owner + ": its type does not fit a " + r.kind.toString());
		}
		if (r.kind == ResourceKind.StorageTexture && r.type.shape != TextureShape.D1 &&
			r.type.shape != TextureShape.D2 && r.type.shape != TextureShape.D2Array &&
			r.type.shape != TextureShape.D3) {
			c.errors.push(owner + ": a storage texture of shape " + r.type.shape.toString() +
				", where WGSL's is 1d, 2d, 2d array or 3d");
		}
		const shared = r.kind == ResourceKind.UniformBlock || r.kind == ResourceKind.StorageBuffer;
		if (shared && holdsBool(m, r.type, [])) {
			c.errors.push(owner + ": a bool is no uniform or storage member, as WGSL's");
		}
		if (r.kind == ResourceKind.StorageBuffer && r.access != Access.ReadWrite &&
			holdsAtomic(m, r.type)) {
			c.errors.push(owner + ": it holds atomics, so its access is read_write, as WGSL's");
		}
	}
	for (const io of m.ios) {
		const owner = "io '" + io.name + "'";
		conditionErrors(c, io.condition, owner);
		if (io.builtin != Builtin.None &&
			!builtinStages(io.builtin, io.direction).includes(io.stage)) {
			c.errors.push(owner + ": " + io.builtin.toString() + " is no " + io.stage.toString() +
				" " + io.direction.toString().toLowerCase() + "put");
		}
		const varying = io.builtin == Builtin.None &&
			(io.stage == ShaderStage.Vertex && io.direction == IoDirection.Out ||
				io.stage == ShaderStage.Fragment && io.direction == IoDirection.In);
		if (varying && isIntegral(io.type) && io.interpolation != Interpolation.Flat) {
			c.errors.push(owner + ": an integer varying is flat");
		}
		if (varying && io.interpolation == Interpolation.Flat && io.sampling != Sampling.Center) {
			c.errors.push(owner + ": a flat varying takes no sampling, as WGSL's");
		}
		if (holdsRuntimeArray(io.type)) { c.errors.push(owner + ": it " + RUNTIME_ARRAY); }
		if (io.builtin == Builtin.None && holdsBool(m, io.type, [])) {
			c.errors.push(owner + ": a bool is no attribute, varying or output, as WGSL's");
		}
		if (io.builtin == Builtin.None && io.type.kind == ShaderTypeKind.Array) {
			c.errors.push(owner + ": an attribute, varying or output is no array, as WGSL's");
		}
	}
	for (const s of m.structs) {
		for (const f of s.members) {
			if (holdsRuntimeArray(f.type)) {
				c.errors.push("struct '" + s.name + "': member '" + f.name + "' " + RUNTIME_ARRAY);
			}
			if (isPredeclaredResult(f.type)) {
				c.errors.push("struct '" + s.name + "': member '" + f.name +
					"' is a predeclared result, " +
					"which WGSL cannot name");
			}
		}
	}
	for (const k of m.constants) {
		const owner = "constant '" + k.name + "'";
		if (holdsRuntimeArray(k.type)) { c.errors.push(owner + ": it " + RUNTIME_ARRAY); }
		constantErrors(c, k.value, owner);
	}
	c.callees = m.functions.map((): int32[] => []);
	c.fragmentOnly = m.functions.map((): string[] => []);
	c.computeOnly = m.functions.map((): string[] => []);
	for (let i = 0; i < m.functions.length; i++) {
		const f = m.functions[i];
		c.current = i;
		const owner = "function '" + f.name + "'";
		conditionErrors(c, f.condition, owner);
		if (holdsRuntimeArray(f.result)) { c.errors.push(owner + ": its result " + RUNTIME_ARRAY); }
		for (const v of f.params.concat(f.locals)) {
			if (holdsRuntimeArray(v.type)) {
				c.errors.push(owner + ": '" + v.name + "' " + RUNTIME_ARRAY);
			}
			if (holdsAtomic(m, v.type)) {
				c.errors.push(owner + ": '" + v.name + "' holds an atomic, which lives only in a " +
					"storage buffer or workgroup memory, as WGSL's");
			}
		}
		for (const s of f.body) { stmtErrors(c, s, f, owner); }
	}
	for (let i = 0; i < m.functions.length; i++) {
		if (reaches(c.callees, i, i, [])) {
			c.errors.push("function '" + m.functions[i].name + "' is recursive");
		}
	}
	for (const w of m.workgroups) {
		if (!isWorkgroupType(w.type)) {
			c.errors.push("workgroup variable '" + w.name + "': it holds a scalar, a vector or " +
				"an array of them");
		}
	}
	for (const v of m.privates) {
		if (v.type.kind != ShaderTypeKind.Scalar && v.type.kind != ShaderTypeKind.Vector) {
			c.errors.push("private variable '" + v.name + "': it holds a scalar or a vector");
		}
	}
	for (const d of m.declarations) {
		const count = match (d.kind) {
			DeclarationKind.Struct => m.structs.length,
			DeclarationKind.Constant => m.constants.length,
			DeclarationKind.Function => m.functions.length,
			DeclarationKind.Workgroup => m.workgroups.length,
		};
		inRange(c, d.index, count as int32, d.kind.toString().toLowerCase(), "declarations");
	}
	let stages: ShaderStage[] = [];
	for (const e of m.entries) {
		const owner = "entry '" + e.name + "'";
		inRange(c, e.functionIndex, m.functions.length as int32, "function", owner);
		if (e.functionIndex >= 0 && e.functionIndex < m.functions.length) {
			stageOnlyErrors(c, e, owner);
		}
		stages.push(e.stage);
		const outputs = m.ios.filter((io) => io.stage == e.stage &&
			io.direction == IoDirection.Out);
		if (e.stage == ShaderStage.Vertex &&
			!outputs.some((io) => io.builtin == Builtin.Position)) {
			c.errors.push(owner + ": a vertex entry writes Position");
		}
		if (e.stage == ShaderStage.Compute && outputs.length > 0) {
			c.errors.push(owner + ": a compute entry has no outputs");
		}
		if (e.workgroupSize.length != 3 || e.workgroupSize.some((n) => n < 1)) {
			c.errors.push(owner + ": the workgroup size is three counts of at least 1");
		}
	}
	if (stages.includes(ShaderStage.Vertex) && stages.includes(ShaderStage.Fragment)) {
		const written = varyings(m, ShaderStage.Vertex, IoDirection.Out);
		const read = varyings(m, ShaderStage.Fragment, IoDirection.In);
		for (let i = 0; i < written.length || i < read.length; i++) {
			const linked = i < written.length && i < read.length &&
				written[i].name == read[i].name && sameShaderType(written[i].type, read[i].type) &&
				sameCondition(written[i].condition, read[i].condition);
			if (!linked) {
				c.errors.push("varying " + String(i) + " differs between the vertex output and " +
					"the fragment input");
			} else if (written[i].interpolation != read[i].interpolation ||
				written[i].sampling != read[i].sampling) {
				c.errors.push("varying " + String(i) +
					" is interpolated differently by the vertex " +
					"output and the fragment input");
			}
		}
	}
	return c.errors;
}
