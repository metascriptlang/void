import { BlockMember } from "../shader/blockMember";
import { ResourceKind } from "../shader/ir";
import { blockMembers } from "../shader/layout";
import { linkedProgram } from "../shader/link";
import { programEffects } from "../void3d/programEffects";

export function membersOf(vertex: string, fragment: string, entry: string, features: string[],
	block: string): BlockMember[] {
	const m = linkedProgram(vertex, fragment, features, programEffects("CORE", entry, features));
	if (!m.ok) { throw new Error("internal: " + entry + " does not link: " + m.error); }
	for (let i = 0; i < m.value.resources.length; i++) {
		const r = m.value.resources[i];
		if (r.kind != ResourceKind.UniformBlock || r.name != block) { continue; }
		const members = blockMembers(m.value, i);
		if (!members.ok) { throw new Error("internal: " + block + ": " + members.error); }
		return members.value;
	}
	throw new Error("internal: " + entry + " has no uniform block " + block);
}
