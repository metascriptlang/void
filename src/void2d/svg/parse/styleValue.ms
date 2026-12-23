import {
	CAP_BUTT,
	CAP_ROUND,
	CAP_SQUARE,
	FILLRULE_EVENODD,
	FILLRULE_NONZERO,
	JOIN_BEVEL,
	JOIN_MITER,
	JOIN_ROUND,
	MAX_DASHES,
	PAINT_ORDER_FILL,
	PAINT_ORDER_MARKERS,
	PAINT_ORDER_STROKE,
} from "../image";
import { Str, atofFloat, ch, eq, sub } from "../text";
import { absf } from "../xform";
import { encodePaintOrder, Parser } from "./state";
import { actualLength, parseCoordinate } from "./coordinate";
import { Item, nextDashItem } from "./token";

export const ID_BYTES: int32 = 63;

export function parseOpacity(value: Str): float32 {
	let val: float32 = value.atofFloat();
	if (val < 0.0) {
		val = 0.0;
	}
	if (val > 1.0) {
		val = 1.0;
	}
	return val;
}

export function parseMiterLimit(value: Str): float32 {
	let val: float32 = value.atofFloat();
	if (val < 0.0) {
		val = 0.0;
	}
	return val;
}

export function parseUrl(x: Str): uint8[] {
	const id: uint8[] = [];
	let i: int32 = 4;
	if (x.ch(i) == "#".code) {
		i += 1;
	}
	while (id.length < ID_BYTES && x.ch(i) != 0 && x.ch(i) != ")".code) {
		id.push(x.ch(i) as uint8);
		i += 1;
	}
	return id;
}

export function bytesOf(x: Str, limit: int32): uint8[] {
	const out: uint8[] = [];
	let i: int32 = 0;
	while (i < limit && x.ch(i) != 0) {
		out.push(x.ch(i) as uint8);
		i += 1;
	}
	return out;
}

export function parseLineCap(x: Str): int32 {
	if (x.eq("butt")) {
		return CAP_BUTT;
	}
	if (x.eq("round")) {
		return CAP_ROUND;
	}
	if (x.eq("square")) {
		return CAP_SQUARE;
	}
	return CAP_BUTT;
}

export function parseLineJoin(x: Str): int32 {
	if (x.eq("miter")) {
		return JOIN_MITER;
	}
	if (x.eq("round")) {
		return JOIN_ROUND;
	}
	if (x.eq("bevel")) {
		return JOIN_BEVEL;
	}
	return JOIN_MITER;
}

export function parseFillRule(x: Str): int32 {
	if (x.eq("nonzero")) {
		return FILLRULE_NONZERO;
	}
	if (x.eq("evenodd")) {
		return FILLRULE_EVENODD;
	}
	return FILLRULE_NONZERO;
}

export function parsePaintOrder(x: Str): int32 {
	if (x.eq("normal") || x.eq("fill stroke markers")) {
		return encodePaintOrder(
			PAINT_ORDER_FILL,
			PAINT_ORDER_STROKE,
			PAINT_ORDER_MARKERS,
		);
	}
	if (x.eq("fill markers stroke")) {
		return encodePaintOrder(
			PAINT_ORDER_FILL,
			PAINT_ORDER_MARKERS,
			PAINT_ORDER_STROKE,
		);
	}
	if (x.eq("markers fill stroke")) {
		return encodePaintOrder(
			PAINT_ORDER_MARKERS,
			PAINT_ORDER_FILL,
			PAINT_ORDER_STROKE,
		);
	}
	if (x.eq("markers stroke fill")) {
		return encodePaintOrder(
			PAINT_ORDER_MARKERS,
			PAINT_ORDER_STROKE,
			PAINT_ORDER_FILL,
		);
	}
	if (x.eq("stroke fill markers")) {
		return encodePaintOrder(
			PAINT_ORDER_STROKE,
			PAINT_ORDER_FILL,
			PAINT_ORDER_MARKERS,
		);
	}
	if (x.eq("stroke markers fill")) {
		return encodePaintOrder(
			PAINT_ORDER_STROKE,
			PAINT_ORDER_MARKERS,
			PAINT_ORDER_FILL,
		);
	}
	return encodePaintOrder(
		PAINT_ORDER_FILL,
		PAINT_ORDER_STROKE,
		PAINT_ORDER_MARKERS,
	);
}

export function parseStrokeDashArray(p: Parser, x: Str, dashes: float32[]): int32 {
	if (x.ch(0) == "n".code) {
		return 0;
	}
	let count: int32 = 0;
	const item = new Item();
	let s: int32 = 0;
	while (x.ch(s) != 0) {
		s = nextDashItem(x, s, item);
		if (item.to == item.from) {
			break;
		}
		if (count < MAX_DASHES) {
			const coordinate = parseCoordinate(
				p,
				x.sub(item.from, item.to),
				0.0,
				actualLength(p),
			);
			dashes[count] = absf(coordinate);
			count += 1;
		}
	}
	let sum: float32 = 0.0;
	for (let i: int32 = 0; i < count; i++) {
		sum = sum + dashes[i];
	}
	if (sum <= 0.000001) {
		count = 0;
	}
	return count;
}
