import { NO_LABEL_TEXT, releaseLabelGlyphs } from "../labelText";
import { releaseIconTile } from "../icon";
import { DrawKind, Changed } from "./records";
import { NO_NODE_2D, NO_PAYLOAD, Scene2D } from "./store";
import { NodeRef, refOf, liveRow, markChanged } from "./nodeRef";
import { dropPictureMask } from "./graphics";
import { releaseLayout } from "./layout";

export function settle(this s: Scene2D, parent: int32, at: int32): void {
	const child: int32 = s.children[parent][at];
	const z: int32 = s.orders[child].zIndex;
	let k: int32 = at;
	while (k > 0 && s.orders[s.children[parent][k - 1]].zIndex > z) {
		s.children[parent][k] = s.children[parent][k - 1];
		k = k - 1;
	}
	const last: int32 = (s.children[parent].length as int32) - 1;
	while (k < last && s.orders[s.children[parent][k + 1]].zIndex < z) {
		s.children[parent][k] = s.children[parent][k + 1];
		k = k + 1;
	}
	s.children[parent][k] = child;
}

export function detach(this s: Scene2D, child: int32): void {
	const parent: int32 = s.parents[child];
	if (parent == NO_NODE_2D) { return; }
	const count: int32 = s.children[parent].length as int32;
	for (let k: int32 = 0; k < count; k++) {
		if (s.children[parent][k] == child) {
			for (let j: int32 = k; j < count - 1; j++) {
				s.children[parent][j] = s.children[parent][j + 1];
			}
			s.children[parent].pop();
			break;
		}
	}
	s.parents[child] = NO_NODE_2D;
	s.markChanged(parent, Changed.Tree);
	s.structureChanged = true;
}

function releaseGlyphs(this s: Scene2D, top: int32): void {
	s.stack.push(top);
	while ((s.stack.length as int32) > 0) {
		const i: int32 = s.stack.pop();
		const payload: int32 = s.payloads[i];
		match (s.kinds[i]) {
			DrawKind.Label => {
				if (payload != NO_LABEL_TEXT) { releaseLabelGlyphs(payload); }
			},
			DrawKind.Icon => {
				if (payload != NO_PAYLOAD) { releaseIconTile(payload); }
			},
			DrawKind.Graphics => {
				if (payload != NO_PAYLOAD) { dropPictureMask(s.meshes[payload]); }
			},
			DrawKind.Group | DrawKind.Rect | DrawKind.Sprite | DrawKind.Anim => {},
			DrawKind.Mask | DrawKind.ScaleGrid | DrawKind.TileGroup => {},
			DrawKind.Underline | DrawKind.Selection => {},
		}
		for (let k: int32 = 0; k < (s.children[i].length as int32); k++) {
			s.stack.push(s.children[i][k]);
		}
	}
}

// Returns the CHILD, not the parent. It used to return the parent, which made
// `const n = s.add(node); n.alpha = 0.5;` - the h2d idiom, `new Bitmap(tile, parent)` with
// the handle kept - silently configure the scene root instead, and
// `s.add(a).addChild(b)` silently make `b` a sibling of `a` rather than its child. Nothing
// read the old return value, so nothing depended on the chaining it offered; what it cost was
// that the obvious reading of `add(x)` was wrong and said nothing.
export function addChild(this n: NodeRef, c: NodeRef): NodeRef {
	const count: int32 = n.scene.children[n.liveRow("addChild")].length as int32;
	return n.addChildAt(c, count);
}

export function addChildAt(this n: NodeRef, c: NodeRef, index: int32): NodeRef {
	const parent: int32 = n.liveRow("addChildAt");
	const child: int32 = c.liveRow("addChildAt");
	const s: Scene2D = n.scene;
	if (c.scene !== s) {
		console.log(`void2d: addChild of node ${child} from another scene under node ${parent}`);
		unreachable;
	}
	if (child == s.root) {
		console.log(`void2d: addChild of the scene root under node ${parent}`);
		unreachable;
	}
	let up: int32 = parent;
	while (up != NO_NODE_2D) {
		if (up == child) {
			console.log(
				`void2d: addChild would put node ${child} under node ${parent}, which is inside it`,
			);
			unreachable;
		}
		up = s.parents[up];
	}
	const from: int32 = s.parents[child];
	if (from != NO_NODE_2D && from != parent) { s.releaseLayout(child); }
	s.detach(child);
	const count: int32 = s.children[parent].length as int32;
	const at: int32 = Math.max(0, Math.min(index, count));
	s.children[parent].push(child);
	for (let k: int32 = count; k > at; k--) {
		s.children[parent][k] = s.children[parent][k - 1];
	}
	s.children[parent][at] = child;
	s.parents[child] = parent;
	s.settle(parent, at);
	s.markChanged(parent, Changed.Tree);
	s.markChanged(child, Changed.Local);
	s.structureChanged = true;
	return c;
}

export function removeChild(this n: NodeRef, c: NodeRef): void {
	const parent: int32 = n.liveRow("removeChild");
	const child: int32 = c.liveRow("removeChild");
	if (c.scene !== n.scene || n.scene.parents[child] != parent) { return; }
	n.scene.detach(child);
	n.scene.releaseGlyphs(child);
	n.scene.releaseLayout(child);
}

export function removeChildren(this n: NodeRef): void {
	const parent: int32 = n.liveRow("removeChildren");
	const s: Scene2D = n.scene;
	const count: int32 = s.children[parent].length as int32;
	if (count == 0) { return; }
	for (let k: int32 = 0; k < count; k++) {
		const child: int32 = s.children[parent][k];
		s.parents[child] = NO_NODE_2D;
		s.releaseGlyphs(child);
		s.releaseLayout(child);
	}
	s.children[parent] = new Array(0);
	s.markChanged(parent, Changed.Tree);
	s.structureChanged = true;
}

export function remove(this n: NodeRef): void {
	const i: int32 = n.liveRow("remove");
	const parent: int32 = n.scene.parents[i];
	if (parent == NO_NODE_2D) { return; }
	n.scene.refOf(parent).removeChild(n);
}

export function parent(this n: NodeRef): NodeRef | null {
	const up: int32 = n.scene.parents[n.liveRow("parent")];
	if (up == NO_NODE_2D) { return null; }
	return n.scene.refOf(up);
}

export function numChildren(this n: NodeRef): int32 {
	return n.scene.children[n.liveRow("numChildren")].length as int32;
}

export function getChildAt(this n: NodeRef, index: int32): NodeRef {
	const i: int32 = n.liveRow("getChildAt");
	const count: int32 = n.scene.children[i].length as int32;
	if (index < 0 || index >= count) {
		console.log(`void2d: getChildAt(${index}) on node ${i}, which has ${count} children`);
		unreachable;
	}
	return n.scene.refOf(n.scene.children[i][index]);
}

export function getChildIndex(this n: NodeRef, c: NodeRef): int32 {
	const i: int32 = n.liveRow("getChildIndex");
	const child: int32 = c.liveRow("getChildIndex");
	if (c.scene !== n.scene) { return -1; }
	for (let k: int32 = 0; k < (n.scene.children[i].length as int32); k++) {
		if (n.scene.children[i][k] == child) { return k; }
	}
	return -1;
}
