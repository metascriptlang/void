import { Bounds2D, Smooth, rgba, whiteTile, identity2d, noFilters, emptyBounds } from "../types";
import { identityHomography } from "../homography";
import { BlendMode } from "../../gpu/state";
import { NO_DEPTH } from "../displayList";
import {
	DrawKind,
	Changed,
	NO_COLOR_MATRIX_ROW,
	NO_SHADER_ROW,
	Local2D,
	Paint2D,
	Content2D,
	Order2D,
	Layout2D,
} from "./records";
import { NO_NODE_2D, NO_SLOT, NO_PAYLOAD, Scene2D, requireOpen } from "./store";
import { NodeRef, refOf } from "./nodeRef";

function freshBits(): BitSet<Changed> {
	return (0 as BitSet<Changed>).incl(Changed.Local);
}

function defaultLocal(): Local2D {
	return { x: 0.0, y: 0.0, scaleX: 1.0, scaleY: 1.0, rotation: 0.0, pivotX: 0.0, pivotY: 0.0 };
}

export function defaultPaint(): Paint2D {
	return {
		color: rgba(1.0, 1.0, 1.0, 1.0),
		alpha: 1.0,
		colorAdd: rgba(0.0, 0.0, 0.0, 0.0),
		colorKey: rgba(0.0, 0.0, 0.0, 0.0),
		colorMatrixRow: NO_COLOR_MATRIX_ROW,
		shaderRow: NO_SHADER_ROW,
		blend: BlendMode.Alpha,
		smooth: Smooth.Inherit,
		tileWrap: false,
	};
}

function defaultContent(): Content2D {
	return {
		w: 0.0, h: 0.0, tile: whiteTile(0.0, 0.0), borderL: 0.0, borderT: 0.0, borderR: 0.0,
		borderB: 0.0,
	};
}

export function defaultOrder(): Order2D {
	return { zIndex: 0, visible: true, name: "", noOverlap: false, layerSlot: false };
}

export function noLayout(): Layout2D {
	return { style: null, lastStyle: null, yg: null };
}

export function newRow(this s: Scene2D, kind: DrawKind, payload: int32): int32 {
	s.requireOpen("creating a node");
	const noBounds: Bounds2D = { xMin: 0.0, yMin: 0.0, xMax: 0.0, yMax: 0.0 };
	const order: Order2D = defaultOrder();
	const reusable: int32 = s.free.length as int32;
	if (reusable > 0) {
		const i: int32 = s.free.pop();
		s.kinds[i] = kind;
		s.payloads[i] = payload;
		s.locals[i] = defaultLocal();
		s.paints[i] = defaultPaint();
		s.contents[i] = defaultContent();
		s.filters[i] = noFilters();
		s.projections[i] = identityHomography();
		s.orders[i] = order;
		s.layouts[i] = noLayout();
		s.parents[i] = NO_NODE_2D;
		s.localMatrices[i] = identity2d();
		s.worlds[i] = identity2d();
		s.bounds[i] = noBounds;
		s.culls[i] = emptyBounds();
		s.slots[i] = NO_SLOT;
		s.alphas[i] = 1.0;
		s.depths[i] = NO_DEPTH;
		s.moved[i] = false;
		s.queued[i] = 0;
		s.propagated[i] = 0;
		s.maskSources[i] = false;
		s.hitShapes.delete(i);
		const listed: boolean = !s.changed[i].isEmpty();
		s.changed[i] = freshBits();
		if (!listed) { s.dirty.push(i); }
		return i;
	}
	const i: int32 = s.kinds.length as int32;
	s.generations.push(1);
	s.kinds.push(kind);
	s.payloads.push(payload);
	s.changed.push(freshBits());
	s.dirty.push(i);
	s.maskSources.push(false);
	s.locals.push(defaultLocal());
	s.paints.push(defaultPaint());
	s.contents.push(defaultContent());
	s.filters.push(noFilters());
	s.projections.push(identityHomography());
	s.orders.push(order);
	s.layouts.push(noLayout());
	s.parents.push(NO_NODE_2D);
	s.children.push(new Array(0));
	s.localMatrices.push(identity2d());
	s.worlds.push(identity2d());
	s.bounds.push(noBounds);
	s.culls.push(emptyBounds());
	s.slots.push(NO_SLOT);
	s.alphas.push(1.0);
	s.depths.push(NO_DEPTH);
	s.moved.push(false);
	s.queued.push(0);
	s.propagated.push(0);
	return i;
}

export function group(this s: Scene2D): NodeRef {
	return s.refOf(s.newRow(DrawKind.Group, NO_PAYLOAD));
}

export function sized(
	this s: Scene2D, kind: DrawKind, payload: int32, w: float32, h: float32,
): int32 {
	const i: int32 = s.newRow(kind, payload);
	s.contents[i] = { ...s.contents[i], w: w, h: h };
	return i;
}
