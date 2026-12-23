import {
	AssignOp,
	BinaryOp,
	Builtin,
	ExprKind,
	FeatureCondition,
	Intrinsic,
	IoDirection,
	ScalarKind,
	ShaderExpr,
	ShaderFunction,
	ShaderStmt,
	ShaderType,
	ShaderTypeKind,
	StmtKind,
	WORKGROUP_STORAGE_LIMIT,
	assignOf,
	binaryOf,
	exprOf,
	intrinsicOf,
	literal,
	scalarType,
	stmtOf,
} from "../ir";
import { workgroupBytes } from "../layout";
import { readsFrom } from "../specialize";
import { Lowering } from "./lowering";
import { shaderField } from "./members";
import { fail } from "./refusal";
import { shaderStage } from "./stageEntry";
import { addIo } from "./stageIo";

function zeroed(place: ShaderExpr): ShaderStmt {
	const t = place.type;
	if (t.kind == ShaderTypeKind.Atomic) {
		return stmtOf(StmtKind.Call, intrinsicOf(Intrinsic.AtomicStore, new ShaderType(),
			[place, literal(scalarType(t.scalar), 0.0)]), []);
	}
	if (t.kind == ShaderTypeKind.Scalar) { return assignOf(place, literal(t, 0.0)); }
	return assignOf(place, exprOf(ExprKind.Construct, t, -1,
		[literal(scalarType(t.scalar), 0.0)]));
}

function zeroedElements(f: ShaderFunction, array: ShaderExpr): ShaderStmt {
	const u32 = scalarType(ScalarKind.U32);
	const at = f.locals.length as int32;
	f.locals.push(shaderField("zeroAt", u32));
	const counter = exprOf(ExprKind.Local, u32, at, []);
	let start = stmtOf(StmtKind.Let, literal(u32, 0.0), []);
	start.local = at;
	let step = assignOf(counter, new ShaderExpr());
	step.assign = AssignOp.Increment;
	let loop = stmtOf(StmtKind.For,
		binaryOf(BinaryOp.Less, scalarType(ScalarKind.Bool), counter,
			literal(u32, array.type.length as float64)),
		[zeroed(exprOf(ExprKind.Index, array.type.element[0], -1, [array, counter]))]);
	loop.init = [start];
	loop.update = [step];
	return loop;
}

export function zeroedWorkgroups(this l: Lowering, f: ShaderFunction): ShaderStmt[] {
	const u32 = scalarType(ScalarKind.U32);
	const stage = l.entry.shaderStage();
	let index = l.module.ios.findIndex((io) => io.stage == stage &&
		io.builtin == Builtin.LocalInvocationIndex);
	if (index < 0) {
		index = l.addIo(stage, "localInvocationIndex", IoDirection.In, u32,
			Builtin.LocalInvocationIndex, new FeatureCondition());
	}
	const zeroes = l.module.workgroups.map((held, w) => {
		const variable = exprOf(ExprKind.Workgroup, held.type, w as int32, []);
		return held.type.kind == ShaderTypeKind.Array ? zeroedElements(f, variable) :
			zeroed(variable);
	});
	const first = binaryOf(BinaryOp.Equal, scalarType(ScalarKind.Bool),
		exprOf(ExprKind.Io, u32, index as int32, []), literal(u32, 0.0));
	const barrier = intrinsicOf(Intrinsic.WorkgroupBarrier, new ShaderType(), []);
	return [stmtOf(StmtKind.If, first, zeroes), stmtOf(StmtKind.Call, barrier, [])];
}

export @comptime function refuseWorkgroupOverflow(this l: Lowering, entryFunction: int32): void {
	const reads = readsFrom(l.module, entryFunction);
	if (!reads.ok) { fail(l.entry.site, reads.error); }
	let bytes: int32 = 0;
	let names: string[] = [];
	for (const w of reads.value.workgroups) {
		bytes += workgroupBytes(l.module, l.module.workgroups[w].type);
		names.push(l.module.workgroups[w].name);
	}
	if (bytes > WORKGROUP_STORAGE_LIMIT) {
		fail(l.entry.site, "compute entry reads workgroup variables '" + names.join("', '") +
			"' of " + String(bytes) + " bytes, past " + String(WORKGROUP_STORAGE_LIMIT) +
			": WebGPU's default maxComputeWorkgroupStorageSize is 16384 (D3D11 and GL " +
			"guarantee 32768), and a program must run on every backend");
	}
}
