// expect: 10:10 warmed.vertex: a CPU build cannot run dpdxFine
import { shader2d } from "../../../src/void2d/appShader";
import { PixelColor } from "../../../src/void2d/shader2d";
import { dpdxFine } from "../../../src/shader/std";

function warm(p: PixelColor): PixelColor {
	return { color: p.color + dpdxFine(p.color), uv: p.uv };
}

shader2d(warmed, warm);
