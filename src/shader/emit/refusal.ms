import { Node, error } from "std/meta";

export @comptime function fail(at: Node, message: string): never {
	error("glsl: " + message, at);
}
