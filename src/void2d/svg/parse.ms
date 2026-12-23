import { SvgImage } from "./image";
import { createParser } from "./parse/state";
import { createGradients } from "./parse/gradient";
import { scaleToViewbox } from "./parse/viewBox";
import { parseXml } from "./parse/xml";

// nsvgParse: the document in `source` (NUL-free bytes) as an image in px at 96 dpi.
export function nsvgParse(
	source: uint8[],
	dpi: float32,
): Result<SvgImage, string> {
	const p = createParser(source, dpi);
	parseXml(p, source.length as int32);
	if (p.refusal != "") {
		return Result.err(p.refusal);
	}
	createGradients(p);
	scaleToViewbox(p);
	const image = new SvgImage();
	image.width = p.imageWidth;
	image.height = p.imageHeight;
	image.shapes = p.shapes;
	return Result.ok(image);
}
