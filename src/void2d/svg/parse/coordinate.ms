import { Str, atofFloat, ch, isDigit, numberEnd, numberItem } from "../text";
import { sqrtf } from "../../../math/mat4";
import { Coord, CoordUnits, Parser, curAttr } from "./state";

export function diagonalLength(width: float32, height: float32): float32 {
	const sum: float32 = width * width + height * height;
	return sqrtf(sum) / sqrtf(2.0);
}

export function actualLength(p: Parser): float32 {
	return diagonalLength(p.viewWidth, p.viewHeight);
}

export function convertToPixels(
	p: Parser,
	value: float32,
	units: CoordUnits,
	orig: float32,
	length: float32,
): float32 {
	const attr = curAttr(p);
	return match (units) {
		CoordUnits.User | CoordUnits.Px => value,
		CoordUnits.Pt => (value / 72.0) * p.dpi,
		CoordUnits.Pc => (value / 6.0) * p.dpi,
		CoordUnits.Mm => (value / 25.4) * p.dpi,
		CoordUnits.Cm => (value / 2.54) * p.dpi,
		CoordUnits.In => value * p.dpi,
		CoordUnits.Em => value * attr.fontSize,
		CoordUnits.Ex => value * attr.fontSize * 0.52,
		CoordUnits.Percent => orig + (value / 100.0) * length,
	};
}

function parseUnits(x: Str, at: int32): CoordUnits {
	const a = x.ch(at);
	const b = x.ch(at + 1);
	if (a == "p".code && b == "x".code) {
		return CoordUnits.Px;
	}
	if (a == "p".code && b == "t".code) {
		return CoordUnits.Pt;
	}
	if (a == "p".code && b == "c".code) {
		return CoordUnits.Pc;
	}
	if (a == "m".code && b == "m".code) {
		return CoordUnits.Mm;
	}
	if (a == "c".code && b == "m".code) {
		return CoordUnits.Cm;
	}
	if (a == "i".code && b == "n".code) {
		return CoordUnits.In;
	}
	if (a == "%".code) {
		return CoordUnits.Percent;
	}
	if (a == "e".code && b == "m".code) {
		return CoordUnits.Em;
	}
	if (a == "e".code && b == "x".code) {
		return CoordUnits.Ex;
	}
	return CoordUnits.User;
}

export function isCoordinate(x: Str): boolean {
	let at: int32 = 0;
	const c = x.ch(0);
	if (c == "-".code || c == "+".code) {
		at = 1;
	}
	return isDigit(x.ch(at)) || x.ch(at) == ".".code;
}

export function parseCoordinateRaw(x: Str): Coord {
	const end = x.numberEnd(0);
	const units = parseUnits(x, end);
	const value = x.numberItem(0, end).atofFloat();
	return { value, units };
}

export function parseCoordinate(
	p: Parser,
	x: Str,
	orig: float32,
	length: float32,
): float32 {
	const coord = parseCoordinateRaw(x);
	return convertToPixels(p, coord.value, coord.units, orig, length);
}
