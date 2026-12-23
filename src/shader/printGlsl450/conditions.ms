import { ConditionKind, FeatureCondition } from "../ir";

function isNever(c: FeatureCondition): boolean {
	return c.kind == ConditionKind.Any && c.operands.length == 0;
}

function conditionText(c: FeatureCondition): string {
	return match (c.kind) {
		ConditionKind.Always => "",
		ConditionKind.Feature => "defined(" + c.feature + ")",
		ConditionKind.Not => "!" + groupedCondition(c.operands[0]),
		ConditionKind.All => c.operands.map((o) => groupedCondition(o)).join(" && "),
		ConditionKind.Any => c.operands.map((o) => groupedCondition(o)).join(" || "),
	};
}

function groupedCondition(c: FeatureCondition): string {
	const joined = c.kind == ConditionKind.All || c.kind == ConditionKind.Any;
	return joined ? "(" + conditionText(c) + ")" : conditionText(c);
}

export function opening(c: FeatureCondition): string {
	if (c.kind == ConditionKind.Feature) { return "#ifdef " + c.feature; }
	if (c.kind == ConditionKind.Not && c.operands[0].kind == ConditionKind.Feature) {
		return "#ifndef " + c.operands[0].feature;
	}
	return "#if " + conditionText(c);
}

export function gated(c: FeatureCondition, text: string): string {
	if (isNever(c)) { return ""; }
	if (c.kind == ConditionKind.Always) { return text; }
	return opening(c) + "\n" + text + "#endif\n";
}
