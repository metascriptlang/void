import { Vec2, Transform2D, Bounds2D, trs2d, vec2 } from "../types";
import { CornerRadii } from "../boxStyle";
import { DrawKind, Changed, Scroll2D } from "./records";
import { NO_NODE_2D, NO_PAYLOAD, Scene2D } from "./store";
import { NodeRef, refOf, liveRow, markChanged, requireKind } from "./nodeRef";
import { sized } from "./rows";

const NO_SCROLL: Scroll2D = {
	x: 0.0, y: 0.0, bounded: false, bounds: { xMin: 0.0, yMin: 0.0, xMax: 0.0, yMax: 0.0 },
	radii: { topLeft: 0.0, topRight: 0.0, bottomRight: 0.0, bottomLeft: 0.0 },
};

export function mask(this s: Scene2D, w: float32, h: float32): NodeRef {
	return s.refOf(s.sized(DrawKind.Mask, NO_PAYLOAD, w, h));
}

export function scroll(this n: NodeRef): Scroll2D {
	const i: int32 = n.liveRow("scroll");
	requireKind(n, i, DrawKind.Mask, "scroll", "a scroll");
	const payload: int32 = n.scene.payloads[i];
	return payload == NO_PAYLOAD ? NO_SCROLL : n.scene.scrolls[payload];
}

function scrollRow(s: Scene2D, i: int32): int32 {
	if (s.payloads[i] != NO_PAYLOAD) { return s.payloads[i]; }
	let row: int32 = s.scrolls.length as int32;
	if ((s.freeScrolls.length as int32) > 0) {
		row = s.freeScrolls.pop();
		s.scrolls[row] = NO_SCROLL;
	} else {
		s.scrolls.push(NO_SCROLL);
	}
	s.payloads[i] = row;
	return row;
}

function clampScroll(v: float32, min: float32, max: float32): float32 {
	if (v < min) { return min; }
	if (v > max) { return max; }
	return v;
}

export function maskRounded(this s: Scene2D, i: int32): boolean {
	if (s.kinds[i] !== DrawKind.Mask || s.payloads[i] == NO_PAYLOAD) { return false; }
	const r: CornerRadii = s.scrolls[s.payloads[i]].radii;
	return r.topLeft > 0.0 || r.topRight > 0.0 || r.bottomRight > 0.0 || r.bottomLeft > 0.0;
}

export function scrollScope(this s: Scene2D, i: int32): boolean {
	if (s.kinds[i] !== DrawKind.Mask || s.payloads[i] == NO_PAYLOAD) { return false; }
	let up: int32 = i;
	while (up != NO_NODE_2D) {
		if (s.kinds[up] === DrawKind.Mask && (s.worlds[up].b != 0.0 || s.worlds[up].c != 0.0
				|| s.maskRounded(up))) {
			return false;
		}
		up = s.parents[up];
	}
	return true;
}

function putScroll(n: NodeRef, call: string, x: float32, y: float32): void {
	const i: int32 = n.liveRow(call);
	requireKind(n, i, DrawKind.Mask, call, "a scroll");
	const s: Scene2D = n.scene;
	const fresh: boolean = s.payloads[i] == NO_PAYLOAD;
	const row: int32 = scrollRow(s, i);
	if (fresh) { s.markChanged(i, Changed.Local); }
	const now: Scroll2D = s.scrolls[row];
	let nx: float32 = x;
	let ny: float32 = y;
	if (now.bounded) {
		nx = clampScroll(x, now.bounds.xMin, now.bounds.xMax - s.contents[i].w);
		ny = clampScroll(y, now.bounds.yMin, now.bounds.yMax - s.contents[i].h);
	}
	if (nx == now.x && ny == now.y) { return; }
	s.scrolls[row] = { ...now, x: nx, y: ny };
	s.markChanged(i, s.scrollScope(i) ? Changed.Scroll : Changed.Local);
}

// CSS `overflow: hidden` with `border-radius`: the Mask clips its children to its rect with these
// corners, antialiased as a UI box with the same radii is.
export function setMaskRadii(this n: NodeRef, radii: CornerRadii): NodeRef {
	const i: int32 = n.liveRow("setMaskRadii");
	requireKind(n, i, DrawKind.Mask, "setMaskRadii", "corner radii");
	if (radii.topLeft < 0.0 || radii.topRight < 0.0 || radii.bottomRight < 0.0
			|| radii.bottomLeft < 0.0) {
		console.log(`void2d: setMaskRadii takes radii of zero or more, not ${radii.topLeft}, ` +
			`${radii.topRight}, ${radii.bottomRight}, ${radii.bottomLeft}`);
		unreachable;
	}
	const s: Scene2D = n.scene;
	if (n.scroll().radii == radii) { return n; }
	const row: int32 = scrollRow(s, i);
	s.scrolls[row] = { ...s.scrolls[row], radii: radii };
	s.markChanged(i, Changed.Local);
	return n;
}

export function setScrollX(this n: NodeRef, x: float32): NodeRef {
	putScroll(n, "setScrollX", x, n.scroll().y);
	return n;
}

export function setScrollY(this n: NodeRef, y: float32): NodeRef {
	putScroll(n, "setScrollY", n.scroll().x, y);
	return n;
}

export function scrollTo(this n: NodeRef, x: float32, y: float32): NodeRef {
	putScroll(n, "scrollTo", x, y);
	return n;
}

export function scrollBy(this n: NodeRef, dx: float32, dy: float32): NodeRef {
	const now: Scroll2D = n.scroll();
	putScroll(n, "scrollBy", now.x + dx, now.y + dy);
	return n;
}

export function setScrollBounds(this n: NodeRef, bounds: Bounds2D | null): NodeRef {
	const i: int32 = n.liveRow("setScrollBounds");
	requireKind(n, i, DrawKind.Mask, "setScrollBounds", "a scroll");
	const fresh: boolean = n.scene.payloads[i] == NO_PAYLOAD;
	const row: int32 = scrollRow(n.scene, i);
	if (fresh) { n.scene.markChanged(i, Changed.Local); }
	const now: Scroll2D = n.scene.scrolls[row];
	if (bounds === null) {
		n.scene.scrolls[row] = { ...now, bounded: false };
	} else {
		n.scene.scrolls[row] = { ...now, bounded: true, bounds: bounds as Bounds2D };
	}
	return n;
}

export function ownScroll(this s: Scene2D, i: int32): Vec2 {
	if (s.kinds[i] !== DrawKind.Mask || s.payloads[i] == NO_PAYLOAD) { return vec2(0.0, 0.0); }
	const sc: Scroll2D = s.scrolls[s.payloads[i]];
	return vec2(sc.x, sc.y);
}

export function childWorldOf(this s: Scene2D, up: int32, world: Transform2D): Transform2D {
	if (s.kinds[up] !== DrawKind.Mask || s.payloads[up] == NO_PAYLOAD) { return world; }
	if (s.scrollScope(up)) { return world; }
	const sc: Scroll2D = s.scrolls[s.payloads[up]];
	return world * trs2d(-sc.x, -sc.y, 0.0, 1.0, 1.0);
}

export function childWorld(this s: Scene2D, up: int32): Transform2D {
	return s.childWorldOf(up, s.worlds[up]);
}
