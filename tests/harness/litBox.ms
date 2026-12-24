import { identityQuat, vec3 } from "../../src/math/math3d";
import { Box, MeshData, addBox } from "../../src/void3d/meshData";
import { MaterialId } from "../../src/void3d/draw";
import { Scene3D, Transform3D } from "../../src/void3d/scene";
import { Camera3D, CameraView, ProjectionKind } from "../../src/void3d/camera";
import { accepted } from "./accepted";
import { placedMesh } from "./placedMesh";
import { addSun } from "./sun";

export function addLitBox(scene: Scene3D, box: Box, material: MaterialId): void {
	let data: MeshData = MeshData.empty();
	const _built = accepted(addBox(data, box), "a box");
	const _placed = placedMesh(scene, Transform3D.identity(), data, material);
	const _sun = addSun(scene, identityQuat(), 1.0);
}

export function boxView(worldOnHeight: float32, width: int32, height: int32): CameraView {
	const camera: Camera3D = {
		position: vec3(0.0, 0.0, 0.0), yaw: 0.5, pitch: 0.5, nearPlane: -10.0, farPlane: 10.0,
		projection: {
			kind: ProjectionKind.Orthographic, worldPerTexel: worldOnHeight / (height as float32),
			snap: false,
		},
	};
	return accepted(camera.resolve(width, height), "the camera");
}
