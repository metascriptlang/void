// Reaches every function tools/allocation3d.ms names; it is emitted as C and never run.
import "./captures";
import "../integration/cardTable";
import "../integration/dirShadow";
import "../integration/renderOrder";
import "../integration/worldLabel";
import { NodeId3D, Scene3D, detach } from "../../src/void3d/scene";

export function reaches(scene: Scene3D, id: NodeId3D): void {
	detach(scene, id);
}
