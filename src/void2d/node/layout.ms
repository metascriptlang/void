import { FlexStyle, LayoutMeasure, YGNode, freeLayoutTreeAt } from "../../../../yoga/src/index";
import { Scene2D } from "./store";
import { NodeRef, refOf, liveRow, setPosition } from "./nodeRef";
import { setSize } from "./content";

export function setLayoutStyle(this n: NodeRef, style: FlexStyle | null): NodeRef {
	const i: int32 = n.liveRow("setLayoutStyle");
	n.scene.layouts[i] = { ...n.scene.layouts[i], style: style };
	return n;
}

export function layoutChildCount(this n: NodeRef): int32 {
	return n.scene.children[n.liveRow("layoutChildCount")].length as int32;
}

export function layoutChildAt(this n: NodeRef, k: int32): NodeRef {
	return n.scene.refOf(n.scene.children[n.liveRow("layoutChildAt")][k]);
}

export function layoutGetStyle(this n: NodeRef): FlexStyle | null {
	return n.scene.layouts[n.liveRow("layoutGetStyle")].style;
}

export function layoutGetLastStyle(this n: NodeRef): FlexStyle | null {
	return n.scene.layouts[n.liveRow("layoutGetLastStyle")].lastStyle;
}

export function layoutSetLastStyle(this n: NodeRef, s: FlexStyle | null): void {
	const i: int32 = n.liveRow("layoutSetLastStyle");
	n.scene.layouts[i] = { ...n.scene.layouts[i], lastStyle: s };
}

export function layoutGetYg(this n: NodeRef): Ptr<YGNode> | null {
	return n.scene.layouts[n.liveRow("layoutGetYg")].yg;
}

export function layoutSetYg(this n: NodeRef, yg: Ptr<YGNode> | null): void {
	const i: int32 = n.liveRow("layoutSetYg");
	n.scene.layouts[i] = { ...n.scene.layouts[i], yg: yg };
}

export function layoutGetMeasure(this n: NodeRef): LayoutMeasure | null {
	n.liveRow("layoutGetMeasure");
	return null;
}

export function layoutSetFrame(
	this n: NodeRef,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
): void {
	n.setPosition(x, y).setSize(w, h);
}

export function releaseLayout(this s: Scene2D, top: int32): void {
	if (s.layouts[top].yg === null) { return; }
	freeLayoutTreeAt(s.refOf(top));
}
