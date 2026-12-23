import { ScalarKind, ShaderType, ShaderTypeKind } from "./shaderType";
import { ConditionKind, FeatureCondition } from "./condition";
import { ShaderModule } from "./module";

export function holdsAtomic(m: ShaderModule, t: ShaderType): boolean {
	if (t.kind == ShaderTypeKind.Atomic) { return true; }
	if (t.kind == ShaderTypeKind.Struct) {
		return t.structIndex >= 0 && t.structIndex < m.structs.length &&
			m.structs[t.structIndex].members.some((f) => holdsAtomic(m, f.type));
	}
	return t.element.some((e) => holdsAtomic(m, e));
}

export function holdsBool(m: ShaderModule, t: ShaderType, seen: int32[]): boolean {
	if ((t.kind == ShaderTypeKind.Scalar || t.kind == ShaderTypeKind.Vector) &&
		t.scalar == ScalarKind.Bool) {
		return true;
	}
	if (t.kind == ShaderTypeKind.Struct) {
		if (t.structIndex < 0 || t.structIndex >= m.structs.length ||
			seen.includes(t.structIndex)) {
			return false;
		}
		seen.push(t.structIndex);
		return m.structs[t.structIndex].members.some((f) => holdsBool(m, f.type, seen));
	}
	return t.element.some((e) => holdsBool(m, e, seen));
}

export class Checker {
	module: ShaderModule = new ShaderModule();
	errors: string[] = [];
	current: int32 = -1;
	callees: int32[][] = [];
	fragmentOnly: string[][] = [];
	computeOnly: string[][] = [];
	uniformLoads: int32 = 0;
}

export function report(c: Checker, owner: string, fault: string): void {
	if (fault != "") { c.errors.push(owner + ": " + fault); }
}

export function noted(list: string[], what: string): void {
	if (!list.includes(what)) { list.push(what); }
}

export function conditionErrors(c: Checker, cond: FeatureCondition, owner: string): void {
	if (cond.kind == ConditionKind.Feature && !c.module.features.includes(cond.feature)) {
		c.errors.push(owner + ": feature '" + cond.feature + "' is not in the module's features");
	}
	for (const o of cond.operands) { conditionErrors(c, o, owner); }
}

export function inRange(c: Checker, index: int32, count: int32, what: string, owner: string): void {
	if (index < 0 || index >= count) {
		c.errors.push(owner + ": " + what + " " + String(index) + " is out of range");
	}
}
