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
	ShaderDeclaration,
	ShaderEntry,
	ShaderIo,
	ShaderModule,
	ShaderResource,
	ShaderStage,
	ShaderStruct,
} from "./module";
import {
	Checker,
	conditionErrors,
	holdsAtomic,
	holdsBool,
	inRange,
	noted,
	report,
} from "./checker";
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

function fitsItsKind(m: ShaderModule, r: ShaderResource): boolean {
	return match (r.kind) {
		ResourceKind.UniformBlock => r.type.kind == ShaderTypeKind.Struct &&
			r.type.structIndex >= 0 && r.type.structIndex < m.structs.length &&
			!m.structs[r.type.structIndex].members.some((f) => !isBlockMember(f.type)),
		ResourceKind.Texture => r.type.kind == ShaderTypeKind.Texture,
		ResourceKind.Sampler => r.type.kind == ShaderTypeKind.Sampler,
		ResourceKind.StorageBuffer => r.type.kind == ShaderTypeKind.RuntimeArray &&
			r.type.element[0].kind == ShaderTypeKind.Struct,
		ResourceKind.StorageTexture => r.type.kind == ShaderTypeKind.StorageTexture,
	};
}

function isStorageShape(shape: TextureShape): boolean {
	return shape == TextureShape.D1 || shape == TextureShape.D2 ||
		shape == TextureShape.D2Array || shape == TextureShape.D3;
}

function bindingErrors(c: Checker, index: int32, owner: string): void {
	const m = c.module;
	const r = m.resources[index];
	if (r.binding < 0) {
		if (m.entries.length > 0) {
			report(c, owner, "an entry's binding is numbered; only a segment's waits for the " +
				"linker");
		}
		return;
	}
	for (let i = 0; i < index; i++) {
		const other = m.resources[i];
		if (other.kind != r.kind && other.group == r.group && other.binding == r.binding) {
			report(c, owner, "binding " + String(r.binding) + " is also '" + other.name + "'");
		}
	}
}

function resourceErrors(c: Checker, index: int32): void {
	const m = c.module;
	const r = m.resources[index];
	const owner = "resource '" + r.name + "'";
	conditionErrors(c, r.condition, owner);
	bindingErrors(c, index, owner);
	if (!fitsItsKind(m, r)) {
		report(c, owner, "its type does not fit a " + r.kind.toString());
	}
	if (r.kind == ResourceKind.StorageTexture && !isStorageShape(r.type.shape)) {
		report(c, owner, "a storage texture of shape " + r.type.shape.toString() +
			", where WGSL's is 1d, 2d, 2d array or 3d");
	}
	const shared = r.kind == ResourceKind.UniformBlock || r.kind == ResourceKind.StorageBuffer;
	if (shared && holdsBool(m, r.type, [])) {
		report(c, owner, "a bool is no uniform or storage member, as WGSL's");
	}
	if (r.kind == ResourceKind.StorageBuffer && r.access != Access.ReadWrite &&
		holdsAtomic(m, r.type)) {
		report(c, owner, "it holds atomics, so its access is read_write, as WGSL's");
	}
}

function ioErrors(c: Checker, io: ShaderIo): void {
	const owner = "io '" + io.name + "'";
	conditionErrors(c, io.condition, owner);
	const authored = io.builtin == Builtin.None;
	if (!authored && !builtinStages(io.builtin, io.direction).includes(io.stage)) {
		report(c, owner, io.builtin.toString() + " is no " + io.stage.toString() + " " +
			io.direction.toString().toLowerCase() + "put");
	}
	const varying = authored &&
		(io.stage == ShaderStage.Vertex && io.direction == IoDirection.Out ||
			io.stage == ShaderStage.Fragment && io.direction == IoDirection.In);
	if (varying && isIntegral(io.type) && io.interpolation != Interpolation.Flat) {
		report(c, owner, "an integer varying is flat");
	}
	if (varying && io.interpolation == Interpolation.Flat && io.sampling != Sampling.Center) {
		report(c, owner, "a flat varying takes no sampling, as WGSL's");
	}
	if (holdsRuntimeArray(io.type)) { report(c, owner, "it " + RUNTIME_ARRAY); }
	if (authored && holdsBool(c.module, io.type, [])) {
		report(c, owner, "a bool is no attribute, varying or output, as WGSL's");
	}
	if (authored && io.type.kind == ShaderTypeKind.Array) {
		report(c, owner, "an attribute, varying or output is no array, as WGSL's");
	}
}

function structErrors(c: Checker, s: ShaderStruct): void {
	const owner = "struct '" + s.name + "'";
	for (const f of s.members) {
		if (holdsRuntimeArray(f.type)) {
			report(c, owner, "member '" + f.name + "' " + RUNTIME_ARRAY);
		}
		if (isPredeclaredResult(f.type)) {
			report(c, owner, "member '" + f.name + "' is a predeclared result, which WGSL " +
				"cannot name");
		}
	}
}

function functionErrors(c: Checker, index: int32): void {
	const f = c.module.functions[index];
	const owner = "function '" + f.name + "'";
	c.current = index;
	conditionErrors(c, f.condition, owner);
	if (holdsRuntimeArray(f.result)) { report(c, owner, "its result " + RUNTIME_ARRAY); }
	for (const v of f.params.concat(f.locals)) {
		if (holdsRuntimeArray(v.type)) { report(c, owner, "'" + v.name + "' " + RUNTIME_ARRAY); }
		if (holdsAtomic(c.module, v.type)) {
			report(c, owner, "'" + v.name + "' holds an atomic, which lives only in a storage " +
				"buffer or workgroup memory, as WGSL's");
		}
	}
	for (const s of f.body) { stmtErrors(c, s, f, owner); }
}

function moduleVariableErrors(c: Checker): void {
	for (const w of c.module.workgroups) {
		if (!isWorkgroupType(w.type)) {
			report(c, "workgroup variable '" + w.name + "'", "it holds a scalar, a vector or an " +
				"array of them");
		}
	}
	for (const v of c.module.privates) {
		if (v.type.kind != ShaderTypeKind.Scalar && v.type.kind != ShaderTypeKind.Vector) {
			report(c, "private variable '" + v.name + "'", "it holds a scalar or a vector");
		}
	}
}

function declarationErrors(c: Checker, d: ShaderDeclaration): void {
	const m = c.module;
	const count = match (d.kind) {
		DeclarationKind.Struct => m.structs.length,
		DeclarationKind.Constant => m.constants.length,
		DeclarationKind.Function => m.functions.length,
		DeclarationKind.Workgroup => m.workgroups.length,
	};
	inRange(c, d.index, count as int32, d.kind.toString().toLowerCase(), "declarations");
}

function entryErrors(c: Checker, e: ShaderEntry): void {
	const m = c.module;
	const owner = "entry '" + e.name + "'";
	inRange(c, e.functionIndex, m.functions.length as int32, "function", owner);
	if (e.functionIndex >= 0 && e.functionIndex < m.functions.length) {
		stageOnlyErrors(c, e, owner);
	}
	const outputs = m.ios.filter((io) => io.stage == e.stage && io.direction == IoDirection.Out);
	if (e.stage == ShaderStage.Vertex && !outputs.some((io) => io.builtin == Builtin.Position)) {
		report(c, owner, "a vertex entry writes Position");
	}
	if (e.stage == ShaderStage.Compute && outputs.length > 0) {
		report(c, owner, "a compute entry has no outputs");
	}
	if (e.workgroupSize.length != 3 || e.workgroupSize.some((n) => n < 1)) {
		report(c, owner, "the workgroup size is three counts of at least 1");
	}
}

function varyingErrors(c: Checker): void {
	const m = c.module;
	const written = varyings(m, ShaderStage.Vertex, IoDirection.Out);
	const read = varyings(m, ShaderStage.Fragment, IoDirection.In);
	for (let i = 0; i < written.length || i < read.length; i++) {
		const linked = i < written.length && i < read.length &&
			written[i].name == read[i].name && sameShaderType(written[i].type, read[i].type) &&
			sameCondition(written[i].condition, read[i].condition);
		if (!linked) {
			c.errors.push("varying " + String(i) + " differs between the vertex output and the " +
				"fragment input");
		} else if (written[i].interpolation != read[i].interpolation ||
			written[i].sampling != read[i].sampling) {
			c.errors.push("varying " + String(i) + " is interpolated differently by the vertex " +
				"output and the fragment input");
		}
	}
}

export function irErrors(m: ShaderModule): string[] {
	const shape = shapeErrors(m);
	return shape.length > 0 ? shape : uniformityErrors(m);
}

export function shapeErrors(m: ShaderModule): string[] {
	let c = new Checker();
	c.module = m;
	for (let i = 0; i < m.resources.length; i++) { resourceErrors(c, i); }
	for (const io of m.ios) { ioErrors(c, io); }
	for (const s of m.structs) { structErrors(c, s); }
	for (const k of m.constants) {
		const owner = "constant '" + k.name + "'";
		if (holdsRuntimeArray(k.type)) { report(c, owner, "it " + RUNTIME_ARRAY); }
		constantErrors(c, k.value, owner);
	}
	c.callees = m.functions.map((): int32[] => []);
	c.fragmentOnly = m.functions.map((): string[] => []);
	c.computeOnly = m.functions.map((): string[] => []);
	for (let i = 0; i < m.functions.length; i++) { functionErrors(c, i); }
	for (let i = 0; i < m.functions.length; i++) {
		if (reaches(c.callees, i, i, [])) {
			c.errors.push("function '" + m.functions[i].name + "' is recursive");
		}
	}
	moduleVariableErrors(c);
	for (const d of m.declarations) { declarationErrors(c, d); }
	for (const e of m.entries) { entryErrors(c, e); }
	if (m.entries.some((e) => e.stage == ShaderStage.Vertex) &&
		m.entries.some((e) => e.stage == ShaderStage.Fragment)) {
		varyingErrors(c);
	}
	return c.errors;
}
