import { Str, atofFloat, ch, isDigit, numberEnd, numberItem } from "../text";
import { sqrtf } from "../xform";
import { Coord, Parser, curAttr } from "./state";

export const UNITS_USER: int32 = 0;
export const UNITS_PX: int32 = 1;
const UNITS_PT: int32 = 2;
const UNITS_PC: int32 = 3;
const UNITS_MM: int32 = 4;
const UNITS_CM: int32 = 5;
const UNITS_IN: int32 = 6;
export const UNITS_PERCENT: int32 = 7;
const UNITS_EM: int32 = 8;
const UNITS_EX: int32 = 9;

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
	units: int32,
	orig: float32,
	length: float32,
): float32 {
	const attr = curAttr(p);
	const result: float32 = match (units) {
		UNITS_USER | UNITS_PX => value,
		UNITS_PT => (value / 72.0) * p.dpi,
		UNITS_PC => (value / 6.0) * p.dpi,
		UNITS_MM => (value / 25.4) * p.dpi,
		UNITS_CM => (value / 2.54) * p.dpi,
		UNITS_IN => value * p.dpi,
		UNITS_EM => value * attr.fontSize,
		UNITS_EX => value * attr.fontSize * 0.52,
		UNITS_PERCENT => orig + (value / 100.0) * length,
		_ => value,
	};
	return result;
}

function parseUnits(x: Str, at: int32): int32 {
	const a = x.ch(at);
	const b = x.ch(at + 1);
	if (a == "p".code && b == "x".code) {
		return UNITS_PX;
	}
	if (a == "p".code && b == "t".code) {
		return UNITS_PT;
	}
	if (a == "p".code && b == "c".code) {
		return UNITS_PC;
	}
	if (a == "m".code && b == "m".code) {
		return UNITS_MM;
	}
	if (a == "c".code && b == "m".code) {
		return UNITS_CM;
	}
	if (a == "i".code && b == "n".code) {
		return UNITS_IN;
	}
	if (a == "%".code) {
		return UNITS_PERCENT;
	}
	if (a == "e".code && b == "m".code) {
		return UNITS_EM;
	}
	if (a == "e".code && b == "x".code) {
		return UNITS_EX;
	}
	return UNITS_USER;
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
	return { value: value, units: units };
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
