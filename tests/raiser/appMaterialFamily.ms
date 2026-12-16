// A guest declares an appMaterial with the source a ship build has, and holds what its host links:
// the rows, and each segment as IR the linker reads back.
import { Vec4f } from "../../src/shader/std";
import { irFromText } from "../../src/shader/irText";
import { LitShaded } from "../../src/void3d/shader3d";
import { appMaterial } from "../../src/void3d/appMaterial";

struct TintBlock {
	tint: Vec4f;
}

struct TintBindings {
	tintParams: TintBlock;
}

function tinted(lit: LitShaded, b: TintBindings): LitShaded {
	return { color: lit.color * b.tintParams.tint, uv: lit.uv, noise: lit.noise };
}

appMaterial(tintedFamily, ["litTextured", "litTexturedCutout"], [tinted]);

const read = irFromText(tintedFamily.segments[0]);
const right = tintedFamily.name == "tintedFamily" && tintedFamily.rows.length == 2 &&
	tintedFamily.segments.length == 1 && read.ok && read.value.resources[0].name == "tintParams";
console.log(right ? "ok" : "FAIL");
