import { Changed, Order2D } from "./records";
import { NO_NODE_2D, Scene2D } from "./store";
import { NodeRef, liveRow, markChanged } from "./nodeRef";
import { settle } from "./tree";

export function order(this n: NodeRef): Order2D { return n.scene.orders[n.liveRow("order")]; }

function putOrder(this s: Scene2D, i: int32, o: Order2D): void {
	if (s.orders[i] == o) { return; }
	const restack: boolean = s.orders[i].zIndex != o.zIndex;
	s.orders[i] = o;
	s.markChanged(i, Changed.Order);
	const parent: int32 = s.parents[i];
	if (restack && parent != NO_NODE_2D) {
		for (let k: int32 = 0; k < (s.children[parent].length as int32); k++) {
			if (s.children[parent][k] == i) { s.settle(parent, k); break; }
		}
		s.markChanged(parent, Changed.Tree);
		s.structureChanged = true;
	}
}

export function setOrder(this n: NodeRef, o: Order2D): NodeRef {
	n.scene.putOrder(n.liveRow("setOrder"), o);
	return n;
}

export function setVisible(this n: NodeRef, visible: boolean): NodeRef {
	const i: int32 = n.liveRow("setVisible");
	n.scene.putOrder(i, { ...n.scene.orders[i], visible: visible });
	return n;
}

export function setZIndex(this n: NodeRef, zIndex: int32): NodeRef {
	const i: int32 = n.liveRow("setZIndex");
	n.scene.putOrder(i, { ...n.scene.orders[i], zIndex: zIndex });
	return n;
}

export function setNoOverlap(this n: NodeRef, promise: boolean): NodeRef {
	const i: int32 = n.liveRow("setNoOverlap");
	n.scene.putOrder(i, { ...n.scene.orders[i], noOverlap: promise });
	return n;
}

export function setLayerSlot(this n: NodeRef, slot: boolean): NodeRef {
	const i: int32 = n.liveRow("setLayerSlot");
	n.scene.putOrder(i, { ...n.scene.orders[i], layerSlot: slot });
	return n;
}

export function setName(this n: NodeRef, name: string): NodeRef {
	const i: int32 = n.liveRow("setName");
	n.scene.putOrder(i, { ...n.scene.orders[i], name: name });
	return n;
}
