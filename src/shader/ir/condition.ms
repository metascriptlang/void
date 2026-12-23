export enum ConditionKind {
	Always,
	Feature,
	Not,
	All,
	Any,
}

export class FeatureCondition {
	kind: ConditionKind = ConditionKind.Always;
	feature: string = "";
	operands: FeatureCondition[] = [];
}

export function featureOn(feature: string): FeatureCondition {
	let c = new FeatureCondition();
	c.kind = ConditionKind.Feature;
	c.feature = feature;
	return c;
}

export function conditionOf(kind: ConditionKind, operands: FeatureCondition[]): FeatureCondition {
	let c = new FeatureCondition();
	c.kind = kind;
	c.operands = operands;
	return c;
}

export function holds(c: FeatureCondition, on: string[]): boolean {
	return match (c.kind) {
		ConditionKind.Always => true,
		ConditionKind.Feature => on.includes(c.feature),
		ConditionKind.Not => !holds(c.operands[0], on),
		ConditionKind.All => !c.operands.some((o) => !holds(o, on)),
		ConditionKind.Any => c.operands.some((o) => holds(o, on)),
	};
}

export function sameCondition(a: FeatureCondition, b: FeatureCondition): boolean {
	if (a.kind != b.kind || a.feature != b.feature || a.operands.length != b.operands.length) {
		return false;
	}
	for (let i = 0; i < a.operands.length; i++) {
		if (!sameCondition(a.operands[i], b.operands[i])) { return false; }
	}
	return true;
}
