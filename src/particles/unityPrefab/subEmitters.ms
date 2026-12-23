import { SubEmitterProperty, SubEmittersModule, SubEmitterType } from "../asset";
import { PrefabError, PrefabErrorKind } from "./error";
import { Place } from "./place";

// The last system whose component is `id`.
function systemOf(ids: Vec<string>, id: string): int32 | null {
	for (let s = (ids.length as int32) - 1; s >= 0; s--) {
		if (ids[s] == id) { return s; }
	}
	return null;
}

// `ids` are the components of the prefab's systems in hierarchy order, `parent` this one's index.
export function readSubEmitters(
	m: Place, ids: Vec<string>, parent: int32, ref links: SubEmittersModule,
): Result<void, PrefabError> {
	links.enabled = try m.flag("enabled");
	links.subEmitters = [];
	const entries: Vec<Place> = try m.items("subEmitters");
	if (!links.enabled) { return Result.ok(null); }
	for (const item of entries) {
		const id: string = try item.reference("emitter");
		const kind: int32 = try item.oneOf("type", 5);
		const bits: int32 = try item.integer("properties");
		const emitProbability: float32 = try item.number("emitProbability");
		if (bits < 0 || bits > 31) {
			return Result.err(item.errorAt("properties", PrefabErrorKind.BadEnum, bits.toString()));
		}
		if (id == "0") { continue; }
		const child: int32 | null = systemOf(ids, id);
		if (child == null) {
			return Result.err(item.errorAt("emitter", PrefabErrorKind.BadReference, id));
		}
		if (child <= parent) {
			const detail: string = `child ${child} is not after parent ${parent}`;
			return Result.err(item.errorAt("emitter", PrefabErrorKind.SubEmitterOrder, detail));
		}
		links.subEmitters.push({
			system: child,
			subEmitterType: kind as SubEmitterType,
			properties: (bits as uint8) as BitSet<SubEmitterProperty>,
			emitProbability,
		});
	}
	return Result.ok(null);
}
