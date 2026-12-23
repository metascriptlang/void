import { ResourceKind, ShaderModule, ShaderType, ShaderTypeKind } from "../ir";
import { StructLayout, storageElementLayout, uniformBlockLayout } from "../layout";

function naturalExtent(m: ShaderModule, t: ShaderType): [int32, int32] {
	if (t.kind == ShaderTypeKind.Scalar || t.kind == ShaderTypeKind.Atomic) { return [4, 4]; }
	if (t.kind == ShaderTypeKind.Vector) { return t.rows == 2 ? [8, 8] : [16, 16]; }
	if (t.kind == ShaderTypeKind.Matrix) {
		const column = t.rows == 2 ? 8 : 16;
		return [column, column * t.columns];
	}
	if (t.kind == ShaderTypeKind.Array) {
		const [align, size] = naturalExtent(m, t.element[0]);
		return [align, size * t.length];
	}
	let align = 1;
	let end = 0;
	for (const f of m.structs[t.structIndex].members) {
		const [a, size] = naturalExtent(m, f.type);
		end = (end + a - 1) / a * a + size;
		align = a > align ? a : align;
	}
	return [align, (end + align - 1) / align * align];
}

// A vec3 followed closer than 16 bytes by the next member keeps its 12 bytes as a packed vector.
function packedMembers(m: ShaderModule, structIndex: int32, layout: StructLayout): boolean[] {
	const members = m.structs[structIndex].members;
	return members.map((f, k) => f.type.kind == ShaderTypeKind.Vector && f.type.rows == 3 &&
		k + 1 < members.length && layout.offsets[k + 1] < layout.offsets[k] + 16);
}

function checkLayout(
	m: ShaderModule,
	structIndex: int32,
	layout: StructLayout,
	owner: string,
	sized: boolean,
): Result<void, string> {
	const s = m.structs[structIndex];
	const packed = packedMembers(m, structIndex, layout);
	let end = 0;
	let maxAlign = 1;
	for (let k = 0; k < s.members.length; k++) {
		const f = s.members[k];
		if (f.type.kind == ShaderTypeKind.Struct) {
			return Result.err(owner + " nests struct '" + f.name + "'");
		}
		// Parked on ~/metascript/.inbox/compiler/2026-10-27-tuple-literal-ternary-arm-destructured-unresolved.md:
		// destructure the ternary directly once that lands.
		const extent: [int32, int32] = packed[k] ? [4, 12] : naturalExtent(m, f.type);
		const [align, size] = extent;
		const offset = (end + align - 1) / align * align;
		if (offset != layout.offsets[k]) {
			return Result.err(owner + ": member '" + f.name + "' sits at byte " +
				String(layout.offsets[k]) + " in the host layout and " + String(offset) +
				" in MSL");
		}
		end = offset + size;
		maxAlign = align > maxAlign ? align : maxAlign;
	}
	const align = packed.includes(true) ? layout.align : maxAlign;
	const natural = (end + align - 1) / align * align;
	if (sized && natural != layout.size) {
		return Result.err(owner + ": an element is " + String(layout.size) +
			" bytes in the host layout and " + String(natural) + " in MSL");
	}
	return Result.ok(null);
}

export struct HostLayouts {
	packed: boolean[][];
	aligns: int32[];
}

export function hostLayouts(m: ShaderModule, resources: int32[]): Result<HostLayouts, string> {
	let packed = m.structs.map((s) => s.members.map((_f) => false));
	let aligns = m.structs.map((_s) => 0);
	let laidOut = m.structs.map((_s) => false);
	for (const index of resources) {
		const r = m.resources[index];
		const uniform = r.kind == ResourceKind.UniformBlock;
		if (!uniform && r.kind != ResourceKind.StorageBuffer) { continue; }
		const layout = uniform ? uniformBlockLayout(m, index) : storageElementLayout(m, index);
		if (!layout.ok) { return Result.err(layout.error); }
		const structIndex = uniform ? r.type.structIndex : r.type.element[0].structIndex;
		const checked = checkLayout(m, structIndex, layout.value,
			(uniform ? "uniform block '" : "storage buffer '") + r.name + "'", !uniform);
		if (!checked.ok) { return Result.err(checked.error); }
		const flags = packedMembers(m, structIndex, layout.value);
		if (laidOut[structIndex] && packed[structIndex].join(",") != flags.join(",")) {
			return Result.err("struct '" + m.structs[structIndex].name + "' is laid out two ways " +
				"by its buffers, so one MSL declaration cannot match both");
		}
		laidOut[structIndex] = true;
		packed[structIndex] = flags;
		if (flags.includes(true)) { aligns[structIndex] = layout.value.align; }
	}
	return Result.ok({ packed, aligns });
}
