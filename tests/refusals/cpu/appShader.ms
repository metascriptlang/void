// expect: 9:10 shader2d: 'warmed' is an app shader, which a CPU build (-d:voidCpu) does not run
import { shader2d } from "../../../src/void2d/appShader";
import { PixelColor } from "../../../src/void2d/shader2d";

function warm(p: PixelColor): PixelColor {
	return { color: p.color, uv: p.uv };
}

shader2d(warmed, warm);
