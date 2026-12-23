import { FillRule, LineCap, LineJoin, MAX_DASHES, PaintOrder } from "../image";
import { Str, atofFloat, ch, eq, startsWith, sub } from "../text";
import { absf } from "../xform";
import { PaintSource, Parser, encodePaintOrder } from "./state";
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

export function parsePaintSource(value: Str): PaintSource {
	if (value.eq("none")) {
		return PaintSource.None;
	}
	return value.startsWith("url(") ? PaintSource.Url : PaintSource.Color;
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

export function parseLineCap(x: Str): LineCap {
	if (x.eq("butt")) {
		return LineCap.Butt;
	}
	if (x.eq("round")) {
		return LineCap.Round;
	}
	if (x.eq("square")) {
		return LineCap.Square;
	}
	return LineCap.Butt;
}

export function parseLineJoin(x: Str): LineJoin {
	if (x.eq("miter")) {
		return LineJoin.Miter;
	}
	if (x.eq("round")) {
		return LineJoin.Round;
	}
	if (x.eq("bevel")) {
		return LineJoin.Bevel;
	}
	return LineJoin.Miter;
}

export function parseFillRule(x: Str): FillRule {
	if (x.eq("nonzero")) {
		return FillRule.NonZero;
	}
	if (x.eq("evenodd")) {
		return FillRule.EvenOdd;
	}
	return FillRule.NonZero;
}

export function parsePaintOrder(x: Str): int32 {
	if (x.eq("normal") || x.eq("fill stroke markers")) {
		return encodePaintOrder(
			PaintOrder.Fill,
			PaintOrder.Stroke,
			PaintOrder.Markers,
		);
	}
	if (x.eq("fill markers stroke")) {
		return encodePaintOrder(
			PaintOrder.Fill,
			PaintOrder.Markers,
			PaintOrder.Stroke,
		);
	}
	if (x.eq("markers fill stroke")) {
		return encodePaintOrder(
			PaintOrder.Markers,
			PaintOrder.Fill,
			PaintOrder.Stroke,
		);
	}
	if (x.eq("markers stroke fill")) {
		return encodePaintOrder(
			PaintOrder.Markers,
			PaintOrder.Stroke,
			PaintOrder.Fill,
		);
	}
	if (x.eq("stroke fill markers")) {
		return encodePaintOrder(
			PaintOrder.Stroke,
			PaintOrder.Fill,
			PaintOrder.Markers,
		);
	}
	if (x.eq("stroke markers fill")) {
		return encodePaintOrder(
			PaintOrder.Stroke,
			PaintOrder.Markers,
			PaintOrder.Fill,
		);
	}
	return encodePaintOrder(
		PaintOrder.Fill,
		PaintOrder.Stroke,
		PaintOrder.Markers,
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
