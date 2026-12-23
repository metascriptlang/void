import { ScalarKind, ShaderType } from "../ir";
import { Decoration, Op, StorageClass, inst } from "./instructions";
import {
	Spirv,
	decorate,
	fresh,
	intConstant,
	memberDecorate,
	name,
	pointerTypeId,
	scalarTypeId,
	variable,
	vectorTypeId,
} from "./spirv";
import { typeId } from "./types";
import { typed } from "./code";
import { splat } from "./constants";

// ANGLE's pre-rotation (TranslatorSPIRV.cpp:415-557, RewriteDfdy.cpp:46-120 @dd43f14): the backend
// pushes the screen's quarter turn, the rows of a 2x2 and an origin, the identity off the screen.
function turnMember(this p: Spirv, member: int32, type: int32): int32 {
	const rows = p.vectorTypeId(ScalarKind.F32, 4);
	const vec2 = p.vectorTypeId(ScalarKind.F32, 2);
	if (p.turnVar == 0) {
		const block = p.fresh();
		inst(p.globals, Op.TypeStruct, [block, rows, vec2]);
		p.decorate(block, Decoration.Block, []);
		p.memberDecorate(block, 0, Decoration.Offset, [0]);
		p.memberDecorate(block, 1, Decoration.Offset, [16]);
		p.turnVar = p.fresh();
		p.variable(p.globals, p.turnVar, StorageClass.PushConstant, block, false);
		p.name(p.turnVar, "screenTurn");
	}
	const at = p.typed(Op.AccessChain, p.pointerTypeId(StorageClass.PushConstant, type),
		[p.turnVar, p.intConstant(ScalarKind.I32, member)]);
	return p.typed(Op.Load, type, [at]);
}

function turnRow(this p: Spirv, rows: int32, first: int32): int32 {
	return p.typed(Op.VectorShuffle, p.vectorTypeId(ScalarKind.F32, 2),
		[rows, rows, first, first + 1]);
}

export function turnedDerivative(
	this p: Spirv,
	t: ShaderType,
	of: int32,
	x: Op,
	y: Op,
	row: int32,
): int32 {
	const type = p.typeId(t);
	const f32 = p.scalarTypeId(ScalarKind.F32);
	const rows = p.turnMember(0, p.vectorTypeId(ScalarKind.F32, 4));
	const along = (opcode: Op, component: int32): int32 => {
		const weight = p.typed(Op.CompositeExtract, f32, [rows, component]);
		return p.typed(Op.FMul, type, [p.typed(opcode, type, [of]), p.splat(t, weight)]);
	};
	const across = along(x, row);
	return p.typed(Op.FAdd, type, [across, along(y, row + 1)]);
}

export function turnedPosition(this p: Spirv, position: int32, origin: boolean): int32 {
	const f32 = p.scalarTypeId(ScalarKind.F32);
	const vec2 = p.vectorTypeId(ScalarKind.F32, 2);
	const vec4 = p.vectorTypeId(ScalarKind.F32, 4);
	const rows = p.turnMember(0, vec4);
	const xy = p.turnRow(position, 0);
	const x = p.typed(Op.Dot, f32, [xy, p.turnRow(rows, 0)]);
	const y = p.typed(Op.Dot, f32, [xy, p.turnRow(rows, 2)]);
	let turned = p.typed(Op.CompositeConstruct, vec2, [x, y]);
	if (origin) { turned = p.typed(Op.FAdd, vec2, [turned, p.turnMember(1, vec2)]); }
	return p.typed(Op.VectorShuffle, vec4, [turned, position, 0, 1, 4, 5]);
}
