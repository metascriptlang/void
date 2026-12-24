// The levels of detail a node names: MSFT_lod's node ids with extras.MSFT_screencoverage, or
// siblings called <name>LOD0, <name>LOD1 and on (docs/ASSETS.md).

import { JsonKind, JsonValue } from "std/serialize/json/types";
import { GltfError, countOf, fieldOf, intValue, isNull, numberAt } from "./gltfJson";

// `nodes` are the levels below the node's own, finest first. `thresholds` are MeshLod.create's.
export struct GltfLevels {
	nodes: Vec<int32>;
	thresholds: Vec<float64>;
	hiddenBelow: float64;
}

export struct GltfNamedLevels {
	finest: int32;
	lower: Vec<int32>;
}

const NO_LEVEL: int32 = -1;
const LEVEL_WORD: string = "LOD";

// h3d.prim.ModelDatabase's lodConfig: where level 1, 2 and 3 begin. A level past them is never drawn.
export function defaultThreshold(level: int32): float64 {
	return match (level) { 0 => 0.5, 1 => 0.2, 2 => 0.01, _ => 0.0 };
}

// With no coverage written the last level is never hidden; one left out of a list switches at half
// the one before.
export function levelsFrom(
	sink nodes: Vec<int32>, coverage: Readonly<Span<float64>>,
): GltfLevels {
	const last: int32 = nodes.length as int32;
	let thresholds: Vec<float64> = [];
	for (let level = 0; level <= last; level++) {
		if (coverage.length == 0) { thresholds.push(level < last ? defaultThreshold(level) : 0.0); }
		else if (level < coverage.length) { thresholds.push(coverage[level]); }
		else { thresholds.push(thresholds[level - 1] * 0.5); }
	}
	for (let level = last - 1; level >= 0; level--) {
		thresholds[level] = Math.max(thresholds[level], thresholds[level + 1]);
	}
	const hiddenBelow: float64 = thresholds[last];
	thresholds.pop();
	return { nodes: move nodes, thresholds: move thresholds, hiddenBelow };
}

export function writtenLevels(
	node: JsonValue, ref cause: string,
): Result<GltfLevels | null, GltfError> {
	const ids: JsonValue = fieldOf(fieldOf(fieldOf(node, "extensions"), "MSFT_lod"), "ids");
	if (isNull(ids)) { return Result.ok(null); }
	if (ids.kind != JsonKind.Array) {
		cause = "MSFT_lod.ids is no list of nodes";
		return Result.err(GltfError.Unsupported);
	}
	let nodes: Vec<int32> = [];
	for (let i = 0; i < countOf(ids); i++) { nodes.push(intValue(ids.at(i))); }
	if (nodes.length == 0) { return Result.ok(null); }
	const written: JsonValue = fieldOf(fieldOf(node, "extras"), "MSFT_screencoverage");
	let coverage: Vec<float64> = [];
	if (!isNull(written)) {
		if (written.kind != JsonKind.Array) {
			cause = "MSFT_screencoverage is no list of numbers";
			return Result.err(GltfError.Unsupported);
		}
		for (let i = 0; i < countOf(written); i++) {
			const share: float32 = try numberAt(written, i);
			if (!Number.isFinite(share) || share < 0.0) {
				cause = `MSFT_screencoverage ${share} is no share of the screen`;
				return Result.err(GltfError.OutOfRange);
			}
			coverage.push(share as float64);
		}
	}
	return Result.ok(levelsFrom(move nodes, coverage));
}

function levelNamed(name: string): int32 {
	const word: int32 = (name.length as int32) - (LEVEL_WORD.length as int32) - 1;
	if (word < 1 || name.substring(word, word + 3) != LEVEL_WORD) { return NO_LEVEL; }
	const digit: int32 = (name.charCodeAt(word + 3) as int32) - 48;
	return digit >= 0 && digit <= 9 ? digit : NO_LEVEL;
}

function modelNamed(name: string): string { return name.substring(0, name.length - 4); }

// Two siblings of one name and level say nothing about which is meant, so such a model stays as it
// is.
export function namedLevels(
	siblings: Readonly<Span<int32>>, names: Readonly<Span<string>>,
): Vec<GltfNamedLevels> {
	let groups: Vec<GltfNamedLevels> = [];
	for (const finest of siblings) {
		if (levelNamed(names[finest]) != 0) { continue; }
		const model: string = modelNamed(names[finest]);
		let at: int32[10] = [-1, -1, -1, -1, -1, -1, -1, -1, -1, -1];
		let twice: boolean = false;
		for (const sibling of siblings) {
			const level: int32 = levelNamed(names[sibling]);
			if (level == NO_LEVEL || modelNamed(names[sibling]) != model) { continue; }
			twice = twice || at[level] >= 0;
			at[level] = sibling;
		}
		let lower: Vec<int32> = [];
		for (let level = 1; level < 10; level++) {
			if (at[level] >= 0) { lower.push(at[level]); }
		}
		if (!twice && lower.length > 0) { groups.push({ finest, lower: move lower }); }
	}
	return groups;
}
