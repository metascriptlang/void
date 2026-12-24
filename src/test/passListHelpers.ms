import { Phase } from "../void3d/material";
import { PassList } from "../void3d/passList";

export function phaseLists(): Vec<PassList> {
	return [
		PassList.forPhase(Phase.Opaque), PassList.forPhase(Phase.Alpha),
		PassList.forPhase(Phase.Additive), PassList.forPhase(Phase.Decal),
		PassList.forPhase(Phase.DecalAfterToneMap), PassList.forPhase(Phase.BeforeToneMap),
		PassList.forPhase(Phase.AfterToneMap), PassList.forPhase(Phase.Overlay),
	];
}

export function sameList(a: PassList, b: PassList): boolean {
	if (a.count != b.count) { return false; }
	for (let i = 0; i < a.count; i++) {
		if (a.indices[i] != b.indices[i] || a.layers[i] != b.layers[i] ||
			a.orders[i] != b.orders[i]) {
			return false;
		}
	}
	return true;
}
