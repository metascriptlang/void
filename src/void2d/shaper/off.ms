import { ShapeDirection, ShapedGlyph } from "./types";
import { stopIn } from "../stop";

function shaperOff(what: string): void {
	stopIn("shaper", `${what} needs the shaper module; build with -d:voidShaper`);
}

export function shaperCompiled(): boolean { return false; }

export function shaperBegin(face: int32, direction: ShapeDirection): void {
	shaperOff("shaperBegin");
}

export function shaperTryBegin(face: int32, direction: ShapeDirection): boolean {
	shaperOff("shaperTryBegin");
	return false;
}

export function shaperFeature(tag: string, value: int32): void {
	shaperOff("shaperFeature");
}

export function shaperCodepoint(codepoint: int32): void {
	shaperOff("shaperCodepoint");
}

export function shaperBreak(): void {
	shaperOff("shaperBreak");
}

export function shaperEnd(): int32 {
	shaperOff("shaperEnd");
	return 0;
}

export function shaperGlyph(index: int32): ShapedGlyph {
	shaperOff("shaperGlyph");
	unreachable;
}
