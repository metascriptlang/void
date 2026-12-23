import { GROUP_WITH_ANY, ORIENT_PRESERVING, TriInfos } from "./triangles";

export struct Groups {
	start: Vec<int32>;
	count: Vec<int32>;
	representative: Vec<int32>;
	orient: Vec<boolean>;
	members: Vec<int32>;
}

function addTriToGroup(ref groups: Groups, g: int32, triIndex: int32): void {
	groups.members[groups.start[g] + groups.count[g]] = triIndex;
	groups.count[g] += 1;
}

function assignRecur(
	triList: Readonly<Span<int32>>,
	ref tris: TriInfos,
	ref groups: Groups,
	myTri: int32,
	g: int32,
): boolean {
	const vertRep = groups.representative[g];
	let i = -1;
	if (triList[3 * myTri] == vertRep) {
		i = 0;
	} else if (triList[3 * myTri + 1] == vertRep) {
		i = 1;
	} else if (triList[3 * myTri + 2] == vertRep) {
		i = 2;
	}
	if (i < 0) { throw new Error("mikkTangents: a group's vertex is not on its triangle"); }

	if (tris.assigned[myTri * 3 + i] == g) { return true; }
	if (tris.assigned[myTri * 3 + i] != -1) { return false; }
	if ((tris.flags[myTri] & GROUP_WITH_ANY) != 0) {
		if (tris.assigned[myTri * 3] == -1 &&
			tris.assigned[myTri * 3 + 1] == -1 &&
			tris.assigned[myTri * 3 + 2] == -1) {
			tris.flags[myTri] &= ~ORIENT_PRESERVING;
			if (groups.orient[g]) { tris.flags[myTri] |= ORIENT_PRESERVING; }
		}
	}
	const orient = (tris.flags[myTri] & ORIENT_PRESERVING) != 0;
	if (orient != groups.orient[g]) { return false; }

	addTriToGroup(groups, g, myTri);
	tris.assigned[myTri * 3 + i] = g;

	const neighL = tris.neighbors[myTri * 3 + i];
	const neighR = tris.neighbors[myTri * 3 + (i > 0 ? i - 1 : 2)];
	if (neighL >= 0) { assignRecur(triList, tris, groups, neighL, g); }
	if (neighR >= 0) { assignRecur(triList, tris, groups, neighR, g); }

	return true;
}

export function build4RuleGroups(
	ref tris: TriInfos,
	ref groups: Groups,
	triList: Readonly<Span<int32>>,
	triangleCount: int32,
): int32 {
	let activeGroups = 0;
	let offset = 0;
	for (let f = 0; f < triangleCount; f++) {
		for (let i = 0; i < 3; i++) {
			if ((tris.flags[f] & GROUP_WITH_ANY) != 0 || tris.assigned[f * 3 + i] != -1) {
				continue;
			}

			const g = activeGroups;
			tris.assigned[f * 3 + i] = g;
			groups.start.push(offset);
			groups.count.push(0);
			groups.representative.push(triList[f * 3 + i]);
			groups.orient.push((tris.flags[f] & ORIENT_PRESERVING) != 0);
			activeGroups++;

			addTriToGroup(groups, g, f);
			const neighL = tris.neighbors[f * 3 + i];
			const neighR = tris.neighbors[f * 3 + (i > 0 ? i - 1 : 2)];
			if (neighL >= 0) { assignRecur(triList, tris, groups, neighL, g); }
			if (neighR >= 0) { assignRecur(triList, tris, groups, neighR, g); }

			offset += groups.count[g];
		}
	}
	return activeGroups;
}
