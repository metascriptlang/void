import { checked, joinedProgram, programModule, stageModule } from "./descriptor/stages";
import { ResourceKind, ShaderModule } from "./ir";
import { irFromText, irText } from "./irText";
import { withoutUnread } from "./specialize";
import { vertexReach } from "./link/reach";
import { hookOf, hookSites, leftOut } from "./link/hookSites";
import { merge } from "./link/merge";
import { Carrier, Reader, addVaryings, registerCarrier, unwrittenReads } from "./link/carriers";
import { siteBody } from "./link/siteBody";
import { pruneDeadFields } from "./link/liveFields";
import { withoutUnreadVaryings } from "./link/varyings";
import { Owned, numberBindings, sharedMember } from "./link/bindings";

export function link(base: ShaderModule, effects: ShaderModule[]): Result<ShaderModule, string> {
	let m = try irFromText(irText(base));
	const vertexFunctions = vertexReach(m);
	const sites = hookSites(m);
	let steps: int32[][] = sites.map((_) => []);
	let owned: Owned[] = [];
	let carriers: Carrier[] = [];
	let readers: Reader[] = [];
	for (const given of effects) {
		const e = try irFromText(irText(given));
		if (try leftOut(m, e, sites)) { continue; }
		const at = try hookOf(m, e, sites);
		const effect = e.functions[e.functions.length - 1].name;
		const index = try merge(m, e, effect);
		for (const r of m.resources) {
			if (r.binding < 0 && !owned.some((o) => o.resource == r.name)) {
				owned.push({ resource: r.name, effect: effect });
			}
		}
		const phase = m.functions[sites[at]].name;
		const vertexSite = vertexFunctions.includes(sites[at]);
		try registerCarrier(m, carriers, readers, effect, index, phase, vertexSite);
		steps[at].push(index);
	}
	try unwrittenReads(m, carriers, readers);
	for (const c of carriers) {
		if (c.writers.length > 0 && c.read.some((r) => r)) { try addVaryings(m, c); }
	}
	for (let k = 0; k < sites.length; k++) {
		let site = m.functions[sites[k]];
		site.body = siteBody(m, site, steps[k], carriers);
	}
	for (const f of m.functions) { pruneDeadFields(m, f); }
	const kept = try withoutUnread(try withoutUnreadVaryings(m));
	try numberBindings(kept, owned);
	try sharedMember(kept, owned);
	return Result.ok(kept);
}

// The `kind` resources the segments add to the program, in the order they declare them: those
// whose name no base stage declares, since merge joins a segment's resource to the base's by name.
export function addedResources(vertexText: string, fragmentText: string, on: string[],
	segmentTexts: string[], kind: ResourceKind): Result<string[], string> {
	let names: string[] = [];
	for (const text of segmentTexts) {
		const segment = try stageModule(text, on, "a segment");
		for (const r of segment.resources) {
			if (r.kind == kind && !names.includes(r.name)) { names.push(r.name); }
		}
	}
	if (names.length == 0) { return Result.ok(names); }
	const base = try joinedProgram(vertexText, fragmentText, on);
	return Result.ok(names.filter((n) => !base.resources.some((r) => r.name == n)));
}

// The binding `m`, the program those segments linked into, gave each of them; -1 for one it does
// not read.
export function addedSlots(m: ShaderModule, vertexText: string, fragmentText: string, on: string[],
	segmentTexts: string[], kind: ResourceKind): Result<int32[], string> {
	const names = try addedResources(vertexText, fragmentText, on, segmentTexts, kind);
	return Result.ok(names.map((n): int32 => {
		const at = m.resources.findIndex((r) => r.name == n);
		return at < 0 ? -1 : m.resources[at].binding;
	}));
}

export function linkedProgram(vertexText: string, fragmentText: string, on: string[],
	segmentTexts: string[]): Result<ShaderModule, string> {
	if (segmentTexts.length == 0) { return programModule(vertexText, fragmentText, on); }
	const m = try joinedProgram(vertexText, fragmentText, on);
	let segments: ShaderModule[] = [];
	for (const text of segmentTexts) { segments.push(try stageModule(text, on, "a segment")); }
	return checked(try link(m, segments), "the program");
}
