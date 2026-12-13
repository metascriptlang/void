// expect: ok
import { materialProgram } from "../../src/shader/program";
import { Vec4f, builtin, hook, vec4f } from "../../src/shader/std";
struct In {
	position: Vec4f;
}
struct Out {
	@builtin(position) position: Vec4f;
}
struct Shaded {
	color: Vec4f;
}
struct Placed {
	position: Vec4f;
}
function plainVs(input: In): Out {
	const placed: Placed = { position: input.position };
	return { position: hook(placed).position };
}
function depthFs(): void {}
function raised(placed: Placed): Placed {
	return { position: placed.position + vec4f(0.0, 0.25, 0.0, 0.0) };
}
function tinted(lit: Shaded): Shaded {
	return { color: lit.color * 0.5 };
}
materialProgram(cast, plainVs, depthFs, [tinted, raised]);
