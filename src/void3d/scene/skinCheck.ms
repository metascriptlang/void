import { VertexLayout, declares, vertexLayoutOf } from "../gpu3d";
import { SkinGeometry } from "../skinGeometry";
import { SkinInfluences } from "../skinInfluences";
import { SkinPalette } from "../skinPalette";
import { MeshData, stride, vertexCount, isIndexed, indexAt, indexCount } from "../meshData";
import { GpuMesh } from "../draw/gpuMesh";
import { MeshId, MaterialId } from "../draw/handles";
import { DrawRange } from "../draw/item";
import { MeshLodPick } from "../meshLod";
import { laidOutAlike, sameIndices } from "./meshMatch";
import { SceneError, Scene3D, meshError, materialError } from "./state";

export function validateSkinNode(
	scene: Scene3D, mesh: MeshId, material: MaterialId, geometry: Readonly<SkinGeometry>,
	palette: int32, range: DrawRange | null, lod: Readonly<MeshLodPick> | null,
): Result<int32, SceneError> {
	if (lod === null) { return validateSkinMesh(scene, mesh, material, geometry, palette, range); }
	let total: int32 = 0;
	for (let level = 0; level < lod.ranges.lodCount; level++) {
		const levelRange = lod.ranges.rangeAt(lod.material, level);
		if (!levelRange.ok) { return Result.err(SceneError.MeshLod); }
		total = try validateSkinMesh(scene, mesh, material, geometry, palette,
			{ base: levelRange.value.base, count: levelRange.value.count });
	}
	return Result.ok(total);
}

export function validateSkinMesh(
	scene: Scene3D, mesh: MeshId, material: MaterialId,
	geometry: Readonly<SkinGeometry>, palette: int32, range: DrawRange | null,
): Result<int32, SceneError> {
	const context = scene.context;
	if (!context.hasMesh(mesh)) { return Result.err(meshError(context, mesh)); }
	if (!context.hasMaterial(material)) { return Result.err(materialError(context, material)); }
	if (geometry.pose.scene.serial != scene.serial) { return Result.err(SceneError.ForeignSkin); }
	if (palette < 0 || palette >= geometry.pose.palettes.length) {
		return Result.err(SceneError.SkinPalette);
	}
	const key = context.materials[material.index].program;
	if (!geometry.resting.source.validIndexStorage() ||
		!context.meshData[mesh.index].validIndexStorage() || !key.skinned || !declares(key) ||
		!sameLayout(
			geometry.resting.source, geometry.resting.influences,
			context.meshes[mesh.index], context.meshData[mesh.index], vertexLayoutOf(key),
		)) {
		return Result.err(SceneError.SkinMesh);
	}
	const total: int32 = context.meshes[mesh.index].elementCount();
	const base: int32 = range === null ? 0 : range.base;
	const elements: int32 = range === null ? total : range.count;
	if (base < 0 || elements < 0 || base % 3 != 0 || elements % 3 != 0 ||
		base > total || elements > total - base) { return Result.err(SceneError.DrawRange); }
	if (!sameContent(geometry.resting.source, context.meshData[mesh.index]) ||
		!drawsPalette(
			geometry.resting.source, geometry.resting.influences, geometry.pose.palettes[palette],
			base, elements,
		)) {
		return Result.err(SceneError.SkinMesh);
	}
	return Result.ok(total);
}

function sameLayout(
	source: Readonly<MeshData>, influences: Readonly<SkinInfluences>,
	drawn: GpuMesh, data: Readonly<MeshData>, layout: VertexLayout,
): boolean {
	const count: int32 = source.vertexCount();
	return count >= 1 && source.hasSkin &&
		source.vertices.length == count * source.stride() &&
		influences.joints.length == count * 4 && influences.weights.length == count * 4 &&
		drawn.layout == layout && drawn.vertexCount == count &&
		drawn.isIndexed() == source.isIndexed() &&
		drawn.index32 == (source.wideIndices !== null) &&
		drawn.elementCount() == (source.isIndexed() ? source.indexCount() : count) &&
		laidOutAlike(data, source);
}

function sameContent(source: Readonly<MeshData>, data: Readonly<MeshData>): boolean {
	for (let i = 0; i < source.vertices.length; i++) {
		if (data.vertices[i] != source.vertices[i]) { return false; }
	}
	return sameIndices(data, source);
}

// Whether each vertex drawn has the weights of `influences`, and slots where `palette` has their
// joints.
function drawsPalette(
	source: Readonly<MeshData>, influences: Readonly<SkinInfluences>,
	palette: Readonly<SkinPalette>, base: int32, elements: int32,
): boolean {
	const count: int32 = source.vertexCount();
	const stride: int32 = source.stride();
	for (let element = base; element < base + elements; element++) {
		const index: uint32 = source.isIndexed() ? source.indexAt(element) : (element as uint32);
		if (index >= (count as uint32)) { return false; }
		const vertex: int32 = index as int32;
		for (let influence = 0; influence < 4; influence++) {
			const at: int32 = vertex * 4 + influence;
			const weights: int32 = vertex * stride + stride - 4;
			if (source.vertices[weights + influence] != influences.weights[at]) { return false; }
			if (influences.weights[at] == 0) { continue; }
			const slot: float32 = source.vertices[weights - 4 + influence];
			if (!Number.isFinite(slot) || slot < 0 || slot >= palette.joints.length ||
				Math.floor(slot) != slot ||
				palette.joints[slot as int32] != influences.joints[at]) {
				return false;
			}
		}
	}
	return true;
}
