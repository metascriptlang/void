import { roomy } from "../roomy";
import { DrawCommand, NO_COMMAND } from "./records";

@inline export function growTo(ref stream: Vec<float32>, length: int32): void {
	if ((stream.length as int32) < length) { stream.length = length; }
}

@inline export function growWords(ref stream: Vec<uint32>, length: int32): void {
	if ((stream.length as int32) < length) { stream.length = length; }
}

export function growCommands(ref stream: Vec<DrawCommand>, length: int32): void {
	while ((stream.length as int32) < length) { stream.push(NO_COMMAND); }
}

export function reserveFloats(ref stream: Vec<float32>, length: int32): void {
	if ((stream.length as int32) < length) { stream.length = roomy(length); }
}

export function reserveWords(ref stream: Vec<uint32>, length: int32): void {
	if ((stream.length as int32) < length) { stream.length = roomy(length); }
}
