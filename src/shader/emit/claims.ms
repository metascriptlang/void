import { Node } from "std/meta";
import { suffixed } from "../names";
import { Lowering } from "./lowering";
import { fail } from "./refusal";

export function isGlslIdentifier(name: string): boolean {
	if (name.startsWith("gl_") || name.indexOf("__") >= 0) { return false; }
	for (let i = 0; i < name.length; i++) {
		const c = name.charCodeAt(i);
		const letter = (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95;
		if (!letter && !(i > 0 && c >= 48 && c <= 57)) { return false; }
	}
	return true;
}

export @comptime function checkName(name: string, at: Node): void {
	if (!isGlslIdentifier(name)) {
		fail(at, "'" + name + "' is no GLSL name: only letters, digits and '_', " +
			"without '__' or the prefix 'gl_'");
	}
}

export @comptime function claim(this l: Lowering, name: string, at: Node): void {
	if (l.globals.indexOf(name) >= 0) {
		fail(at, "'" + name + "' names two things in one stage");
	}
	l.globals.push(name);
}

export @comptime function claimMember(
	this l: Lowering,
	name: string,
	slot: int32,
	at: Node,
): void {
	if (l.blockMembers.some((b) => b.key == name && b.index == slot)) { return; }
	l.claim(name, at);
	l.blockMembers.push({ key: name, index: slot });
}

export function varyingName(this l: Lowering, name: string): string {
	return suffixed(name, l.attributeNames);
}
