import { Str, ch, isDigit, isSpace, numberEnd, sub } from "../text";

export class Item {
	from: int32 = 0;
	to: int32 = 0;
}

// nsvg__getNextDashItem: the item's end; the item runs from the returned start.
export function nextDashItem(x: Str, from: int32, item: Item): int32 {
	let s = from;
	while (x.ch(s) != 0 && (isSpace(x.ch(s)) || x.ch(s) == ",".code)) {
		s += 1;
	}
	item.from = s;
	let n: int32 = 0;
	while (x.ch(s) != 0 && !isSpace(x.ch(s)) && x.ch(s) != ",".code) {
		n += 1;
		s += 1;
	}
	item.to = item.from + Math.min(n, 63);
	return s;
}

// nsvg__getNextPathItemWhenArcFlag
export function nextArcFlagItem(x: Str, from: int32, item: Item): int32 {
	item.from = from;
	item.to = from;
	let s = from;
	while (x.ch(s) != 0 && (isSpace(x.ch(s)) || x.ch(s) == ",".code)) {
		s += 1;
	}
	if (x.ch(s) == 0) {
		return s;
	}
	if (x.ch(s) == "0".code || x.ch(s) == "1".code) {
		item.from = s;
		item.to = s + 1;
		return s + 1;
	}
	return s;
}

// nsvg__getNextPathItem
export function nextPathItem(x: Str, from: int32, item: Item): int32 {
	let s = from;
	item.from = from;
	item.to = from;
	while (x.ch(s) != 0 && (isSpace(x.ch(s)) || x.ch(s) == ",".code)) {
		s += 1;
	}
	if (x.ch(s) == 0) {
		return s;
	}
	const c = x.ch(s);
	if (c == "-".code || c == "+".code || c == ".".code || isDigit(c)) {
		const end = x.numberEnd(s);
		item.from = s;
		item.to = s + Math.min(end - s, 63);
		return end;
	}
	item.from = s;
	item.to = s + 1;
	return s + 1;
}

export function itemStr(x: Str, item: Item): Str {
	return x.sub(item.from, item.to);
}
