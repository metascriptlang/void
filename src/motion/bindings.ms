import { MotionValue } from "pulse/src/document";
import { MotionBinding } from "pulse/src/player";
import { NodeRef } from "../void2d/node";
import { NodeId3D, Scene3D } from "../void3d/scene";
import { NodeBinding, nodeProperty, readNode, writeNode } from "./bindings/nodeBinding";
import {
	ObjectBinding, objectProperty, readObject, writeObject,
} from "./bindings/objectBinding";
import { nodeTarget, objectRotation, objectTarget } from "./bindings/targets";
import { fail } from "./bindings/values";

export { NodeProperty, NodeBinding, readNode, writeNode } from "./bindings/nodeBinding";
export {
	ObjectProperty, ObjectBinding, ObjectRotation, readObject, writeObject,
} from "./bindings/objectBinding";

function refuseRotationOverlap(slot: string, properties: string[]): void {
	const quaternion = properties.some((p: string): boolean => p.startsWith("quat"));
	const euler = properties.some((p: string): boolean => p.startsWith("rotation"));
	if (quaternion && euler) {
		fail(slot +
			" binds a quaternion rotation and Euler rotation angles; both write one rotation");
	}
}

function refuseScaleOverlap(slot: string, properties: string[]): void {
	if (!properties.includes("scale")) { return; }
	for (const property of properties) {
		if (property !== "scale" && property.startsWith("scale")) {
			fail(slot + ".scale and " + slot + "." + property + " both write one scale");
		}
	}
}

export class VoidBindings {
	bindings: MotionBinding[] = [];

	node(slot: string, node: NodeRef, properties: string[]): void {
		refuseScaleOverlap(slot, properties);
		for (const name of properties) {
			const b: NodeBinding = { slot, name, node, property: nodeProperty(slot, name) };
			this.bindings.push({
				slot,
				property: name,
				write: (value: MotionValue): void => { writeNode(b, value); },
				read: (): MotionValue => readNode(b),
				target: nodeTarget(b),
			});
		}
	}

	object(slot: string, scene: Scene3D, id: NodeId3D, properties: string[]): void {
		refuseScaleOverlap(slot, properties);
		refuseRotationOverlap(slot, properties);
		const rotation = objectRotation(scene, id);
		for (const name of properties) {
			const property = objectProperty(slot, name);
			const b: ObjectBinding = { slot, name, scene, id, property, rotation };
			this.bindings.push({
				slot,
				property: name,
				write: (value: MotionValue): void => { writeObject(b, value); },
				read: (): MotionValue => readObject(b),
				target: objectTarget(b),
			});
		}
	}
}
