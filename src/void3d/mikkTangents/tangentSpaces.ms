import { Groups } from "./groups";
import { SORT_SEED, nextSeed } from "./random";
import { GROUP_WITH_ANY, TriInfos } from "./triangles";
import {
	MikkVec3, normalOf, normalizedIfNotZero, positionOf, projectedOff, vadd, vdot, veq, vscale,
	vsub,
} from "./vectors";

export struct TSpace {
	vOs: MikkVec3;
	magS: float32;
	vOt: MikkVec3;
	magT: float32;
	counter: int32;
	orient: boolean;
}

function averagedTSpace(a: TSpace, b: TSpace): TSpace {
	if (a.magS == b.magS && a.magT == b.magT && veq(a.vOs, b.vOs) && veq(a.vOt, b.vOt)) {
		return { ...a, counter: 0, orient: false };
	}
	return {
		vOs: vadd(a.vOs, b.vOs).normalizedIfNotZero(),
		magS: 0.5 * (a.magS + b.magS),
		vOt: vadd(a.vOt, b.vOt).normalizedIfNotZero(),
		magT: 0.5 * (a.magT + b.magT),
		counter: 0,
		orient: false,
	};
}

function quickSortMembers(members: Span<int32>, iLeft: int32, iRight: int32, seedIn: uint32): void {
	const seed = nextSeed(seedIn);
	let iL = iLeft;
	let iR = iRight;
	const index = (seed % ((iR - iL + 1) as uint32)) as int32;
	const iMid = members[index + iL];

	do {
		while (members[iL] < iMid) { iL++; }
		while (members[iR] > iMid) { iR--; }

		if (iL <= iR) {
			const swapped = members[iL];
			members[iL] = members[iR];
			members[iR] = swapped;
			iL++;
			iR--;
		}
	} while (iL <= iR);

	if (iLeft < iR) { quickSortMembers(members, iLeft, iR, seed); }
	if (iL < iRight) { quickSortMembers(members, iL, iRight, seed); }
}

function evalTSpace(
	faceIndices: Readonly<Span<int32>>,
	faceCount: int32,
	triList: Readonly<Span<int32>>,
	tris: Readonly<TriInfos>,
	attributes: Readonly<Span<float32>>,
	vertexRepresentative: int32,
): TSpace {
	let resOs: MikkVec3 = { x: 0.0, y: 0.0, z: 0.0 };
	let resOt: MikkVec3 = { x: 0.0, y: 0.0, z: 0.0 };
	let resMagS: float32 = 0;
	let resMagT: float32 = 0;
	let angleSum: float32 = 0;

	for (let face = 0; face < faceCount; face++) {
		const f = faceIndices[face];
		if ((tris.flags[f] & GROUP_WITH_ANY) != 0) { continue; }

		let i = -1;
		if (triList[3 * f] == vertexRepresentative) {
			i = 0;
		} else if (triList[3 * f + 1] == vertexRepresentative) {
			i = 1;
		} else if (triList[3 * f + 2] == vertexRepresentative) {
			i = 2;
		}
		if (i < 0) { throw new Error("mikkTangents: a subgroup's vertex is not on its triangle"); }

		const n = normalOf(attributes, triList[3 * f + i]);
		const vOs = projectedOff(tris.vOs[f], n);
		const vOt = projectedOff(tris.vOt[f], n);

		const i2 = triList[3 * f + (i < 2 ? i + 1 : 0)];
		const i1 = triList[3 * f + i];
		const i0 = triList[3 * f + (i > 0 ? i - 1 : 2)];

		const p0 = positionOf(attributes, i0);
		const p1 = positionOf(attributes, i1);
		const p2 = positionOf(attributes, i2);
		const v1 = projectedOff(vsub(p0, p1), n);
		const v2 = projectedOff(vsub(p2, p1), n);

		let fCos: float32 = vdot(v1, v2);
		fCos = fCos > 1 ? 1 : (fCos < -1 ? -1 : fCos);
		const fAngle = Math.acos(fCos as float64) as float32;
		const fMagS = tris.magS[f];
		const fMagT = tris.magT[f];

		resOs = vadd(resOs, vscale(fAngle, vOs));
		resOt = vadd(resOt, vscale(fAngle, vOt));
		resMagS += fAngle * fMagS;
		resMagT += fAngle * fMagT;
		angleSum += fAngle;
	}

	resOs = resOs.normalizedIfNotZero();
	resOt = resOt.normalizedIfNotZero();
	if (angleSum > 0) {
		resMagS /= angleSum;
		resMagT /= angleSum;
	}

	return { vOs: resOs, magS: resMagS, vOt: resOt, magT: resMagT, counter: 0, orient: false };
}

export function generateTSpaces(
	ref tspaces: Vec<TSpace>,
	tris: Readonly<TriInfos>,
	groups: Readonly<Groups>,
	activeGroups: int32,
	triList: Readonly<Span<int32>>,
	thresCos: float32,
	attributes: Readonly<Span<float32>>,
): void {
	let maxFaces = 0;
	for (let g = 0; g < activeGroups; g++) {
		if (maxFaces < groups.count[g]) { maxFaces = groups.count[g]; }
	}
	if (maxFaces == 0) { return; }

	let tmpMembers: Vec<int32> = new Array(maxFaces);

	for (let g = 0; g < activeGroups; g++) {
		const groupStart = groups.start[g];
		const groupCount = groups.count[g];
		let uniStart: Vec<int32> = [];
		let uniCount: Vec<int32> = [];
		let uniMembers: Vec<int32> = [];
		let subGroupTSpace: Vec<TSpace> = [];

		for (let i = 0; i < groupCount; i++) {
			const f = groups.members[groupStart + i];
			let index = -1;
			if (tris.assigned[f * 3] == g) {
				index = 0;
			} else if (tris.assigned[f * 3 + 1] == g) {
				index = 1;
			} else if (tris.assigned[f * 3 + 2] == g) {
				index = 2;
			}
			if (index < 0) {
				throw new Error("mikkTangents: a group's triangle does not belong to it");
			}

			const n = normalOf(attributes, triList[f * 3 + index]);
			const vOs = projectedOff(tris.vOs[f], n);
			const vOt = projectedOff(tris.vOt[f], n);
			const orgFace1 = tris.orgFace[f];

			let members = 0;
			for (let j = 0; j < groupCount; j++) {
				const t = groups.members[groupStart + j];
				const vOs2 = projectedOff(tris.vOs[t], n);
				const vOt2 = projectedOff(tris.vOt[t], n);

				const any = ((tris.flags[f] | tris.flags[t]) & GROUP_WITH_ANY) != 0;
				const sameOrgFace = orgFace1 == tris.orgFace[t];

				const fCosS = vdot(vOs, vOs2);
				const fCosT = vdot(vOt, vOt2);

				if (any || sameOrgFace || (fCosS > thresCos && fCosT > thresCos)) {
					tmpMembers[members] = t;
					members++;
				}
			}

			if (members > 1) { quickSortMembers(tmpMembers, 0, members - 1, SORT_SEED); }

			let found = false;
			let l = 0;
			while (l < uniStart.length && !found) {
				found = uniCount[l] == members;
				for (let m = 0; found && m < members; m++) {
					found = tmpMembers[m] == uniMembers[uniStart[l] + m];
				}
				if (!found) { l++; }
			}

			if (!found) {
				uniStart.push(uniMembers.length);
				uniCount.push(members);
				for (let m = 0; m < members; m++) { uniMembers.push(tmpMembers[m]); }
				subGroupTSpace.push(
					evalTSpace(
						tmpMembers, members, triList, tris, attributes, groups.representative[g],
					),
				);
			}

			const outAt = tris.orgFace[f] * 3 + index;
			const orient = groups.orient[g];
			if (tspaces[outAt].counter == 1) {
				let averaged = averagedTSpace(tspaces[outAt], subGroupTSpace[l]);
				averaged.counter = 2;
				averaged.orient = orient;
				tspaces[outAt] = averaged;
			} else {
				let copied = subGroupTSpace[l];
				copied.counter = 1;
				copied.orient = orient;
				tspaces[outAt] = copied;
			}
		}
	}
}

export function degenEpilogue(
	ref tspaces: Vec<TSpace>,
	tris: Readonly<TriInfos>,
	triList: Readonly<Span<int32>>,
	goodCount: int32,
	totalCount: int32,
): void {
	for (let t = goodCount; t < totalCount; t++) {
		for (let i = 0; i < 3; i++) {
			const index1 = triList[t * 3 + i];
			let j = 0;
			while (j < 3 * goodCount && triList[j] != index1) { j++; }

			if (j < 3 * goodCount) {
				const srcAt = tris.orgFace[j / 3] * 3 + j % 3;
				const dstAt = tris.orgFace[t] * 3 + i;
				tspaces[dstAt] = tspaces[srcAt];
			}
		}
	}
}
