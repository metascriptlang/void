import { IdentifierData, MacroInvocationData, Node, NodeKind, TypeArrayData } from "std/meta";
import { Interpolation, Sampling } from "../ir";
import { decorator } from "./decorators";
import { Lowering } from "./lowering";
import { fail } from "./refusal";
import { glslType, isInteger } from "./valueTypes";

@comptime function interpolateWord(d: Node, at: int32): string {
	const words = (d as MacroInvocationData).macroArgs;
	if (words.length < 1 || words.length > 2) {
		fail(d, "@interpolate takes a kind and an optional sampling");
	}
	const a = words[at];
	if (a.kind != NodeKind.Identifier) { fail(d, "@interpolate takes names"); }
	return (a as IdentifierData).name;
}

export @comptime function interpolationOf(
	this l: Lowering,
	t: Node,
	at: Node,
	decorators: Node[],
): Interpolation {
	const value = t.kind == NodeKind.TypeArray ? (t as TypeArrayData).typExprElement : t;
	const integral = isInteger(l.glslType(value, at));
	const d = decorator(decorators, "interpolate");
	if (d == null) { return integral ? Interpolation.Flat : Interpolation.Perspective; }
	const kind = interpolateWord(d, 0);
	if (kind == "flat") {
		if ((d as MacroInvocationData).macroArgs.length > 1) {
			fail(d, "@interpolate(flat) takes no sampling, as WGSL's");
		}
		return Interpolation.Flat;
	}
	if (integral) { fail(d, "an integer varying is @interpolate(flat), as WGSL's"); }
	return match (kind) {
		"linear" => Interpolation.Linear,
		"perspective" => Interpolation.Perspective,
		_ => fail(d, "@interpolate takes flat, linear or perspective, as WGSL's"),
	};
}

export @comptime function samplingOf(decorators: Node[]): Sampling {
	const d = decorator(decorators, "interpolate");
	if (d == null || (d as MacroInvocationData).macroArgs.length < 2) { return Sampling.Center; }
	return match (interpolateWord(d, 1)) {
		"center" => Sampling.Center,
		"centroid" => Sampling.Centroid,
		"sample" => Sampling.Sample,
		_ => fail(d, "@interpolate's sampling is center, centroid or sample, as WGSL's"),
	};
}

export @comptime function noInterpolate(decorators: Node[], what: string): void {
	const d = decorator(decorators, "interpolate");
	if (d != null) { fail(d, "@interpolate sits on a varying, not " + what + ", as WGSL's"); }
}
