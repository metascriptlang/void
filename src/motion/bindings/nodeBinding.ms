import { MotionValue, ValueKind, colorValue, numberValue } from "pulse/src/document";
import {
	NodeRef, local, paint, setAlpha, setColor, setPivot, setRotation, setScale, setScaleX,
	setScaleY, setX, setY,
} from "../../void2d/node";
import { Color } from "../../void2d/types";
import { fail, numberOf, uniformScale } from "./values";

export enum NodeProperty {
	X,
	Y,
	Rotation,
	Scale,
	ScaleX,
	ScaleY,
	PivotX,
	PivotY,
	Alpha,
	Color,
}

export function nodeProperty(slot: string, name: string): NodeProperty {
	switch (name) {
		case "x": return NodeProperty.X;
		case "y": return NodeProperty.Y;
		case "rotation": return NodeProperty.Rotation;
		case "scale": return NodeProperty.Scale;
		case "scaleX": return NodeProperty.ScaleX;
		case "scaleY": return NodeProperty.ScaleY;
		case "pivotX": return NodeProperty.PivotX;
		case "pivotY": return NodeProperty.PivotY;
		case "alpha": return NodeProperty.Alpha;
		case "color": return NodeProperty.Color;
		default: fail(slot + "." + name + " is not a Void 2D node property");
	}
}

export struct NodeBinding {
	slot: string;
	name: string;
	node: NodeRef;
	property: NodeProperty;
}

export function writeNode(b: NodeBinding, value: MotionValue): void {
	const node = b.node;
	if (!node.isLive()) { return; }
	if (b.property === NodeProperty.Color) {
		if (value.kind !== ValueKind.Color) {
			fail(b.slot + "." + b.name + " is bound as a colour");
		}
		const c = value.color;
		const color: Color = {
			r: c.r as float32, g: c.g as float32, b: c.b as float32, a: c.a as float32,
		};
		node.setColor(color);
		return;
	}
	const v = numberOf(b.slot, b.name, value);
	switch (b.property) {
		case NodeProperty.X: node.setX(v); break;
		case NodeProperty.Y: node.setY(v); break;
		case NodeProperty.Rotation: node.setRotation(v); break;
		case NodeProperty.Scale: node.setScale(v); break;
		case NodeProperty.ScaleX: node.setScaleX(v); break;
		case NodeProperty.ScaleY: node.setScaleY(v); break;
		case NodeProperty.PivotX: node.setPivot(v, node.local().pivotY); break;
		case NodeProperty.PivotY: node.setPivot(node.local().pivotX, v); break;
		case NodeProperty.Alpha: node.setAlpha(v); break;
		default: fail(b.slot + "." + b.name + " has no Void 2D write");
	}
}

export function readNode(b: NodeBinding): MotionValue {
	const node = b.node;
	switch (b.property) {
		case NodeProperty.X: return numberValue(node.local().x);
		case NodeProperty.Y: return numberValue(node.local().y);
		case NodeProperty.Rotation: return numberValue(node.local().rotation);
		case NodeProperty.Scale: return numberValue(uniformScale(b.slot, [node.local().scaleX, node.local().scaleY]));
		case NodeProperty.ScaleX: return numberValue(node.local().scaleX);
		case NodeProperty.ScaleY: return numberValue(node.local().scaleY);
		case NodeProperty.PivotX: return numberValue(node.local().pivotX);
		case NodeProperty.PivotY: return numberValue(node.local().pivotY);
		case NodeProperty.Alpha: return numberValue(node.paint().alpha);
		case NodeProperty.Color: {
			const c = node.paint().color;
			return colorValue(c.r, c.g, c.b, c.a);
		}
	}
}
