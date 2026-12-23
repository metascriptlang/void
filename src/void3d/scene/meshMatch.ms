import { MeshData, indexAt, indexCount } from "../meshData";

export function laidOutAlike(a: Readonly<MeshData>, b: Readonly<MeshData>): boolean {
	return a.vertices.length == b.vertices.length && a.indexCount() == b.indexCount() &&
		a.hasSkin == b.hasSkin && a.hasUvs == b.hasUvs &&
		a.hasTangents == b.hasTangents && a.hasUvB == b.hasUvB;
}

export function sameIndices(a: Readonly<MeshData>, b: Readonly<MeshData>): boolean {
	for (let i = 0; i < b.indexCount(); i++) {
		if (a.indexAt(i) != b.indexAt(i)) { return false; }
	}
	return true;
}
