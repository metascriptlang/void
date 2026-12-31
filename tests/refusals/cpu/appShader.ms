// expect: 10:10 warmed.vertex: a CPU build cannot run a derivative of what is no plain varying
import { shader2d } from "../../../src/void2d/appShader";
import { PixelColor } from "../../../src/void2d/shader2d";
import { dpdx } from "../../../src/shader/std";

function warm(p: PixelColor): PixelColor {
	return { color: p.color + dpdx(p.color), uv: p.uv };
}

shader2d(warmed, warm);
