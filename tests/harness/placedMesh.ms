import { MeshData } from "../../src/void3d/meshData";
import { MaterialId, addMeshData } from "../../src/void3d/draw";
import { NodeId3D, Scene3D, Transform3D, addMeshNode } from "../../src/void3d/scene";
import { accepted } from "./accepted";

export function placedMesh(
	scene: Scene3D, at: Transform3D, data: MeshData, material: MaterialId,
): NodeId3D {
	const mesh = accepted(addMeshData(scene.context, data), "a mesh");
	return accepted(addMeshNode(scene, scene.rootId(), at, mesh, material), "a node");
}
