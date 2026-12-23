import { FontError, FontStyle } from "./types";

export struct RegisteredFace {
	path: string;
	family: string;
	weight: int32;
	style: FontStyle;
}

let registered: Vec<RegisteredFace> = [];

export function addRegisteredFace(face: RegisteredFace): void {
	registered.push(face);
}

function weightRank(desired: int32, weight: int32): int32 {
	if (desired >= 400 && desired <= 500) {
		if (weight >= desired && weight <= 500) { return weight - desired; }
		if (weight < desired) { return 1000 + desired - weight; }
		return 2000 + weight - 500;
	}
	if (desired < 400) {
		if (weight <= desired) { return desired - weight; }
		return 1000 + weight - desired;
	}
	if (weight >= desired) { return weight - desired; }
	return 1000 + desired - weight;
}

export function bestFace(
	family: string, weight: int32, style: FontStyle,
): Result<RegisteredFace, FontError> {
	let styleMatches: boolean = false;
	for (const r of registered) {
		styleMatches = styleMatches || (r.family.equals(family) && r.style == style);
	}
	let best: int32 = -1;
	let bestRank: int32 = 0;
	for (let i = 0; i < (registered.length as int32); i++) {
		const r = registered[i];
		if (!r.family.equals(family) || (styleMatches && r.style != style)) { continue; }
		const rank: int32 = weightRank(weight, r.weight);
		if (best < 0 || rank < bestRank) {
			best = i;
			bestRank = rank;
		}
	}
	return best < 0 ? Result.err(FontError.NoFamily) : Result.ok(registered[best]);
}
