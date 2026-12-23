import { ShaderType } from "../ir";
import { GlslStd, Op, StorageClass, inst } from "./instructions";
import { Spirv, fail, fresh, variable } from "./spirv";
import { typeId } from "./types";

export function emit(this p: Spirv, opcode: Op, operands: int32[]): void {
	if (p.constantOwner != "") {
		p.fail("constant '" + p.constantOwner + "' is no constant expression");
		return;
	}
	inst(p.body, opcode, operands);
}

export function typed(this p: Spirv, opcode: Op, type: int32, operands: int32[]): int32 {
	const id = p.fresh();
	p.emit(opcode, [type, id].concat(operands));
	return id;
}

export function ext(this p: Spirv, t: ShaderType, instruction: GlslStd, args: int32[]): int32 {
	return p.typed(Op.ExtInst, p.typeId(t), [p.glsl, instruction as int32].concat(args));
}

export function label(this p: Spirv, id: int32): void {
	p.emit(Op.Label, [id]);
	p.block = id;
	p.terminated = false;
}

export function branch(this p: Spirv, target: int32): void {
	p.emit(Op.Branch, [target]);
	p.terminated = true;
}

export function localVariable(this p: Spirv, t: ShaderType): int32 {
	const type = p.typeId(t);
	const id = p.fresh();
	p.variable(p.vars, id, StorageClass.Function, type, true);
	return id;
}
