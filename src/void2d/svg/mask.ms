import { SvgImage } from "./image";
import { drawTinyPaths } from "./mask/tinyPaths";
import { freeSlot, takeSlot } from "./mask/slots";
import { nsvgParse } from "./parse";
import { fixedPointRefusal, rasterize } from "./rasterize";
import { SvgRefusal, SvgStatus } from "./refusal";
import { scanSource } from "./scan";
import { formatG } from "../../math/formatG";

export { maskImageOf, maskLive } from "./mask/slots";

const MAX_SOURCE_BYTES: int32 = 16 * 1024 * 1024;
const MAX_PARSED_SIDE: float32 = 1000000.0;
export const MAX_MASK_SIDE: float32 = 8192.0;
const DPI: float32 = 96.0;

let reason: string = "";
let parsedCount: int32 = 0;
let releasedCount: int32 = 0;

export function maskReason(): string {
	return reason;
}

function refuseWith(refusal: SvgRefusal): int32 {
	reason = refusal.reason;
	return refusal.status as int32;
}

function bytesBeforeNul(source: string): uint8[] {
	const bytes: uint8[] = [];
	const total = source.byteLength();
	for (let i: int32 = 0; i < total; i++) {
		const c = source.byteAt(i);
		if (c == 0) {
			break;
		}
		bytes.push(c as uint8);
	}
	return bytes;
}

function checkSource(
	source: string,
	bytes: uint8[],
): Result<void, SvgRefusal> {
	const length = bytes.length as int32;
	if (length > MAX_SOURCE_BYTES) {
		return Result.err({
			status: SvgStatus.TooLarge,
			reason: `source of ${length} bytes, over the ${MAX_SOURCE_BYTES} byte limit`,
		});
	}
	return scanSource(source, bytes);
}

function keepImage(parsed: Result<SvgImage, string>): Result<int32, SvgRefusal> {
	if (!parsed.ok) {
		return Result.err({ status: SvgStatus.Unsupported, reason: parsed.error });
	}
	const image = parsed.value;
	if (
		!(
			image.width > 0.0 &&
			image.height > 0.0 &&
			image.width < MAX_PARSED_SIDE &&
			image.height < MAX_PARSED_SIDE
		)
	) {
		return Result.err({
			status: SvgStatus.NoSize,
			reason: `size ${formatG(image.width as float64)}x${formatG(image.height as float64)}`,
		});
	}
	try drawTinyPaths(image);
	const largest: float32 = MAX_MASK_SIDE / Math.max(image.width, image.height);
	const overflow = fixedPointRefusal(image, largest, MAX_MASK_SIDE);
	if (overflow !== null) {
		return Result.err({ status: SvgStatus.Unsupported, reason: overflow });
	}
	return takeSlot(image);
}

// void2dSvgMaskParse: a handle above zero, or a status below it with the reason in maskReason().
export function maskParse(source: string): int32 {
	reason = "";
	const bytes = bytesBeforeNul(source);
	const checked = checkSource(source, bytes);
	if (!checked.ok) {
		return refuseWith(checked.error);
	}
	const kept = keepImage(nsvgParse(bytes, DPI));
	parsedCount += 1;
	if (!kept.ok) {
		releasedCount += 1;
		return refuseWith(kept.error);
	}
	return kept.value;
}

export function maskFree(handle: int32): int32 {
	if (!freeSlot(handle)) {
		return SvgStatus.BadHandle as int32;
	}
	releasedCount += 1;
	return 0;
}

export function maskParsed(): int32 {
	return parsedCount;
}

export function maskReleased(): int32 {
	return releasedCount;
}

// void2dSvgMaskRasterize: the image fitted into width x height, centred, as an alpha mask.
export function maskRasterize(
	image: SvgImage,
	width: int32,
	height: int32,
): Vec<uint8> {
	const scaleX: float32 = (width as float32) / image.width;
	const scaleY: float32 = (height as float32) / image.height;
	const scale: float32 = scaleX < scaleY ? scaleX : scaleY;
	const fittedX: float32 = image.width * scale;
	const fittedY: float32 = image.height * scale;
	const offsetX: float32 = ((width as float32) - fittedX) * 0.5;
	const offsetY: float32 = ((height as float32) - fittedY) * 0.5;
	return rasterize(image, offsetX, offsetY, scale, width, height);
}
