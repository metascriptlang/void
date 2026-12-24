import { NO_DEPTH } from "../displayList";
import { Changed } from "./records";
import { NodeRef, liveRow, markChanged } from "./nodeRef";

// h2d.ObjectFollower with its depthMask: the node and what is under it stand `depth` deep in the
// screen's depth buffer, 0 near to 1 far. What already stands nearer there hides them pixel by pixel,
// and they hide what is drawn deeper after them. Outside 0 to 1 nothing of them shows. The screen
// needs a depth buffer, setScreenDepth(true) before gfxSetup.
export function setDepth(this n: NodeRef, depth: float32): NodeRef {
	const i: int32 = n.liveRow("setDepth");
	const was: float32 = n.scene.depths[i];
	if (was == depth) { return n; }
	n.scene.depths[i] = depth;
	n.scene.markChanged(i, was == NO_DEPTH ? Changed.Order : Changed.Depth);
	return n;
}

export function clearDepth(this n: NodeRef): NodeRef {
	const i: int32 = n.liveRow("clearDepth");
	if (n.scene.depths[i] == NO_DEPTH) { return n; }
	n.scene.depths[i] = NO_DEPTH;
	n.scene.markChanged(i, Changed.Order);
	return n;
}
