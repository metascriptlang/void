import { normalOf, positionOf, texCoordOf, vsub } from "./vectors";

const GRID_CELLS: int32 = 2048;
const INT32_MIN: int32 = -2147483648;

// The C casts a float to int; out of range or NaN it yields INT_MIN on x86-64.
function truncatedToInt32(f: float32): int32 {
	if (!(f >= -2147483648.0 && f < 2147483648.0)) { return INT32_MIN; }
	return f as int32;
}

function gridCellOf(fMin: float32, fMax: float32, fVal: float32): int32 {
	const fIndex: float32 = (GRID_CELLS as float32) * ((fVal - fMin) / (fMax - fMin));
	const index = truncatedToInt32(fIndex);
	return index < GRID_CELLS ? (index >= 0 ? index : 0) : GRID_CELLS - 1;
}

export function weldVertices(
	triList: Span<int32>,
	attributes: Readonly<Span<float32>>,
	triangleCount: int32,
): void {
	const total = triangleCount * 3;
	let vMin = positionOf(attributes, 0);
	let vMax = vMin;
	for (let i = 1; i < total; i++) {
		const vP = positionOf(attributes, triList[i]);
		if (vMin.x > vP.x) { vMin.x = vP.x; } else if (vMax.x < vP.x) { vMax.x = vP.x; }
		if (vMin.y > vP.y) { vMin.y = vP.y; } else if (vMax.y < vP.y) { vMax.y = vP.y; }
		if (vMin.z > vP.z) { vMin.z = vP.z; } else if (vMax.z < vP.z) { vMax.z = vP.z; }
	}

	const vDim = vsub(vMax, vMin);
	let channel = 0;
	let fMin = vMin.x;
	let fMax = vMax.x;
	if (vDim.y > vDim.x && vDim.y > vDim.z) {
		channel = 1;
		fMin = vMin.y;
		fMax = vMax.y;
	} else if (vDim.z > vDim.x) {
		channel = 2;
		fMin = vMin.z;
		fMax = vMax.z;
	}

	let cellOfCorner: Vec<int32> = new Array(total);
	let hashCount: Vec<int32> = new Array(GRID_CELLS);
	for (let i = 0; i < total; i++) {
		const vP = positionOf(attributes, triList[i]);
		const fVal = channel == 0 ? vP.x : (channel == 1 ? vP.y : vP.z);
		const cell = gridCellOf(fMin, fMax, fVal);
		cellOfCorner[i] = cell;
		hashCount[cell] += 1;
	}

	let hashOffsets: Vec<int32> = new Array(GRID_CELLS);
	for (let k = 1; k < GRID_CELLS; k++) {
		hashOffsets[k] = hashOffsets[k - 1] + hashCount[k - 1];
	}

	let hashTable: Vec<int32> = new Array(total);
	let hashFilled: Vec<int32> = new Array(GRID_CELLS);
	for (let i = 0; i < total; i++) {
		const cell = cellOfCorner[i];
		hashTable[hashOffsets[cell] + hashFilled[cell]] = i;
		hashFilled[cell] += 1;
	}

	let maxCount = hashCount[0];
	for (let k = 1; k < GRID_CELLS; k++) {
		if (maxCount < hashCount[k]) { maxCount = hashCount[k]; }
	}
	let tmpVert: Vec<float32> = new Array(maxCount * 3);
	let tmpIndex: Vec<int32> = new Array(maxCount);

	for (let k = 0; k < GRID_CELLS; k++) {
		const entries = hashCount[k];
		if (entries < 2) { continue; }
		const tableAt = hashOffsets[k];
		for (let e = 0; e < entries; e++) {
			const i = hashTable[tableAt + e];
			const vP = positionOf(attributes, triList[i]);
			tmpVert[e * 3] = vP.x;
			tmpVert[e * 3 + 1] = vP.y;
			tmpVert[e * 3 + 2] = vP.z;
			tmpIndex[e] = i;
		}
		mergeVertsFast(triList, tmpVert, tmpIndex, attributes, 0, entries - 1);
	}
}

function swapTmpVerts(tmpVert: Span<float32>, tmpIndex: Span<int32>, a: int32, b: int32): void {
	for (let c = 0; c < 3; c++) {
		const swapped = tmpVert[a * 3 + c];
		tmpVert[a * 3 + c] = tmpVert[b * 3 + c];
		tmpVert[b * 3 + c] = swapped;
	}
	const swappedIndex = tmpIndex[a];
	tmpIndex[a] = tmpIndex[b];
	tmpIndex[b] = swappedIndex;
}

function mergeVertsFast(
	triList: Span<int32>,
	tmpVert: Span<float32>,
	tmpIndex: Span<int32>,
	attributes: Readonly<Span<float32>>,
	iLIn: int32,
	iRIn: int32,
): void {
	let fvMin: Vec<float32> = [tmpVert[iLIn * 3], tmpVert[iLIn * 3 + 1], tmpVert[iLIn * 3 + 2]];
	let fvMax: Vec<float32> = [fvMin[0], fvMin[1], fvMin[2]];
	for (let l = iLIn + 1; l <= iRIn; l++) {
		for (let c = 0; c < 3; c++) {
			if (fvMin[c] > tmpVert[l * 3 + c]) { fvMin[c] = tmpVert[l * 3 + c]; }
			if (fvMax[c] < tmpVert[l * 3 + c]) { fvMax[c] = tmpVert[l * 3 + c]; }
		}
	}

	const dx: float32 = fvMax[0] - fvMin[0];
	const dy: float32 = fvMax[1] - fvMin[1];
	const dz: float32 = fvMax[2] - fvMin[2];

	let channel = 0;
	if (dy > dx && dy > dz) { channel = 1; } else if (dz > dx) { channel = 2; }

	const fSep: float32 = 0.5 * (fvMax[channel] + fvMin[channel]);

	if (!Number.isFinite(fSep)) { return; }

	if (fSep >= fvMax[channel] || fSep <= fvMin[channel]) {
		for (let l = iLIn; l <= iRIn; l++) {
			const i = tmpIndex[l];
			const index = triList[i];
			const vP = positionOf(attributes, index);
			const vN = normalOf(attributes, index);
			const vT = texCoordOf(attributes, index);

			let notFound = true;
			let l2 = iLIn;
			let i2rec = -1;
			while (l2 < l && notFound) {
				const i2 = tmpIndex[l2];
				const index2 = triList[i2];
				const vP2 = positionOf(attributes, index2);
				const vN2 = normalOf(attributes, index2);
				const vT2 = texCoordOf(attributes, index2);
				i2rec = i2;

				if (vP.x == vP2.x && vP.y == vP2.y && vP.z == vP2.z &&
					vN.x == vN2.x && vN.y == vN2.y && vN.z == vN2.z &&
					vT.x == vT2.x && vT.y == vT2.y && vT.z == vT2.z) {
					notFound = false;
				} else {
					l2++;
				}
			}

			if (!notFound) { triList[i] = triList[i2rec]; }
		}
		return;
	}

	let iL = iLIn;
	let iR = iRIn;
	while (iL < iR) {
		let readyLeftSwap = false;
		let readyRightSwap = false;
		while (!readyLeftSwap && iL < iR) {
			readyLeftSwap = !(tmpVert[iL * 3 + channel] < fSep);
			if (!readyLeftSwap) { iL++; }
		}
		while (!readyRightSwap && iL < iR) {
			readyRightSwap = tmpVert[iR * 3 + channel] < fSep;
			if (!readyRightSwap) { iR--; }
		}

		if (readyLeftSwap && readyRightSwap) {
			swapTmpVerts(tmpVert, tmpIndex, iL, iR);
			iL++;
			iR--;
		}
	}

	if (iL == iR) {
		const readyRightSwap = tmpVert[iR * 3 + channel] < fSep;
		if (readyRightSwap) { iL++; } else { iR--; }
	}

	if (iLIn < iR) { mergeVertsFast(triList, tmpVert, tmpIndex, attributes, iLIn, iR); }
	if (iL < iRIn) { mergeVertsFast(triList, tmpVert, tmpIndex, attributes, iL, iRIn); }
}
