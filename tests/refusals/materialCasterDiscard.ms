// expect: 25:17 materialProgram 'cast': link: effect 'cutLit' works on phase 'Shaded', which this depth-only program has no hook site for, and it discards
import { materialProgram } from "../../src/shader/program";
import { Vec4f, builtin, discard, hook, vec4f } from "../../src/shader/std";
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
function cutLit(lit: Shaded): Shaded {
	if (lit.color.w < 0.5) { discard(); }
	return lit;
}
materialProgram(cast, plainVs, depthFs, [cutLit]);
