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
	return match (name) {
		"x" => NodeProperty.X,
		"y" => NodeProperty.Y,
		"rotation" => NodeProperty.Rotation,
		"scale" => NodeProperty.Scale,
		"scaleX" => NodeProperty.ScaleX,
		"scaleY" => NodeProperty.ScaleY,
		"pivotX" => NodeProperty.PivotX,
		"pivotY" => NodeProperty.PivotY,
		"alpha" => NodeProperty.Alpha,
		"color" => NodeProperty.Color,
		_ => fail(slot + "." + name + " is not a Void 2D node property"),
	};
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
	match (b.property) {
		NodeProperty.X => { node.setX(v); },
		NodeProperty.Y => { node.setY(v); },
		NodeProperty.Rotation => { node.setRotation(v); },
		NodeProperty.Scale => { node.setScale(v); },
		NodeProperty.ScaleX => { node.setScaleX(v); },
		NodeProperty.ScaleY => { node.setScaleY(v); },
		NodeProperty.PivotX => { node.setPivot(v, node.local().pivotY); },
		NodeProperty.PivotY => { node.setPivot(node.local().pivotX, v); },
		NodeProperty.Alpha => { node.setAlpha(v); },
		NodeProperty.Color => { fail(b.slot + "." + b.name + " has no Void 2D write"); },
	}
}

export function readNode(b: NodeBinding): MotionValue {
	const node = b.node;
	return match (b.property) {
		NodeProperty.X => numberValue(node.local().x),
		NodeProperty.Y => numberValue(node.local().y),
		NodeProperty.Rotation => numberValue(node.local().rotation),
		NodeProperty.Scale =>
			numberValue(uniformScale(b.slot, [node.local().scaleX, node.local().scaleY])),
		NodeProperty.ScaleX => numberValue(node.local().scaleX),
		NodeProperty.ScaleY => numberValue(node.local().scaleY),
		NodeProperty.PivotX => numberValue(node.local().pivotX),
		NodeProperty.PivotY => numberValue(node.local().pivotY),
		NodeProperty.Alpha => numberValue(node.paint().alpha),
		NodeProperty.Color => colorOf(node.paint().color),
	};
}

function colorOf(c: Color): MotionValue { return colorValue(c.r, c.g, c.b, c.a); }
