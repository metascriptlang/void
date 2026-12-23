import {
	FillRule,
	LineCap,
	LineJoin,
	Paint,
	PaintKind,
	Path,
	Shape,
	SvgImage,
} from "./image";
import { nsvgParse } from "./parse";
import { fixedPointRefusal, rasterize } from "./rasterize";
import { SvgRefusal, SvgStatus } from "./refusal";
import { scanSource } from "./scan";
import { formatG } from "../../math/formatG";

const MAX_SOURCE_BYTES: int32 = 16 * 1024 * 1024;
const MAX_PARSED_SIDE: float32 = 1000000.0;
export const MAX_MASK_SIDE: float32 = 8192.0;
const DPI: float32 = 96.0;
const DOT_POINTS: int32 = 13;
const TINY_PATH_OF_STROKE: float32 = 0.05;
const DOT_KAPPA: float32 = 0.5522847498;
const MAX_SLOTS: int32 = 0xffff;
const MAX_GENERATION: int32 = 0x7fff;

let reason: string = "";
let parsedCount: int32 = 0;
let releasedCount: int32 = 0;
let slotImages: (SvgImage | null)[] = [];
let slotGenerations: int32[] = [];
let capacity: int32 = 0;

export function maskReason(): string {
	return reason;
}

function refuseWith(refusal: SvgRefusal): int32 {
	reason = refusal.reason;
	return refusal.status as int32;
}

function dotPath(
	x: float32,
	y: float32,
	radius: float32,
	round: boolean,
): Path {
	const k: float32 = DOT_KAPPA * radius;
	const r = radius;
	const path = new Path();
	if (round) {
		path.pts = [
			x + r,
			y,
			x + r,
			y + k,
			x + k,
			y + r,
			x,
			y + r,
			x - k,
			y + r,
			x - r,
			y + k,
			x - r,
			y,
			x - r,
			y - k,
			x - k,
			y - r,
			x,
			y - r,
			x + k,
			y - r,
			x + r,
			y - k,
			x + r,
			y,
		];
	} else {
		path.pts = [
			x - r,
			y - r,
			x - r,
			y - r,
			x + r,
			y - r,
			x + r,
			y - r,
			x + r,
			y - r,
			x + r,
			y + r,
			x + r,
			y + r,
			x + r,
			y + r,
			x - r,
			y + r,
			x - r,
			y + r,
			x - r,
			y + r,
			x - r,
			y - r,
			x - r,
			y - r,
		];
	}
	path.npts = DOT_POINTS;
	path.closed = true;
	path.bounds = [x - r, y - r, x + r, y + r];
	return path;
}

function extentOf(path: Path): float32 {
	const width: float32 = path.bounds[2] - path.bounds[0];
	const height: float32 = path.bounds[3] - path.bounds[1];
	return width > height ? width : height;
}

function dotShape(shape: Shape, cap: Path): Shape {
	return {
		...shape,
		fill: { ...shape.stroke },
		stroke: new Paint(),
		strokeDashArray: [...shape.strokeDashArray],
		fillRule: FillRule.NonZero,
		bounds: [...cap.bounds],
		xform: [...shape.xform],
		paths: [cap],
	};
}

function unsupported(reason: string): Result<void, SvgRefusal> {
	return Result.err({ status: SvgStatus.Unsupported, reason });
}

// A path far smaller than its stroke is a dot that nanosvg's stroker drops: draw it as a shape.
function drawTinyPaths(image: SvgImage): Result<void, SvgRefusal> {
	for (let s: int32 = 0; s < (image.shapes.length as int32); s++) {
		const shape = image.shapes[s];
		const stroked =
			shape.stroke.kind != PaintKind.None &&
			shape.strokeWidth > 0.0 &&
			shape.visible;
		if (!stroked) {
			continue;
		}
		let p: int32 = 0;
		while (p < (shape.paths.length as int32)) {
			const path = shape.paths[p];
			const extent = extentOf(path);
			const limit: float32 = shape.strokeWidth * TINY_PATH_OF_STROKE;
			const tiny = extent <= limit;
			const round = path.closed
				? shape.strokeLineJoin == LineJoin.Round
				: shape.strokeLineCap == LineCap.Round;
			const square = !path.closed && shape.strokeLineCap == LineCap.Square;
			const butt = !path.closed && shape.strokeLineCap == LineCap.Butt;
			if (!tiny || butt) {
				p += 1;
				continue;
			}
			if (!round && !square) {
				return unsupported(
					"a stroked path much smaller than its stroke width without round joins",
				);
			}
			if (shape.stroke.kind != PaintKind.Color) {
				return unsupported("a tiny stroked path with a gradient stroke");
			}
			if (shape.strokeDashCount > 0) {
				return unsupported("a tiny stroked path with a dash array");
			}
			const cx: float32 = (path.bounds[0] + path.bounds[2]) * 0.5;
			const cy: float32 = (path.bounds[1] + path.bounds[3]) * 0.5;
			const radius: float32 = shape.strokeWidth * 0.5;
			const cap = dotPath(cx, cy, radius, round);
			image.shapes.splice(s + 1, 0, dotShape(shape, cap));
			shape.paths.splice(p, 1);
		}
	}
	return Result.ok(null);
}

function handleOf(slot: int32): int32 {
	return (slotGenerations[slot] << 16) | (slot + 1);
}

function takeSlot(image: SvgImage): Result<int32, SvgRefusal> {
	for (let i: int32 = 0; i < capacity; i++) {
		if (slotImages[i] == null && slotGenerations[i] != 0) {
			slotImages[i] = image;
			return Result.ok(handleOf(i));
		}
	}
	if (capacity >= MAX_SLOTS) {
		return Result.err({
			status: SvgStatus.NoMemory,
			reason: `more than ${MAX_SLOTS} SVGs alive or retired`,
		});
	}
	const grown = Math.min(capacity > 0 ? capacity * 2 : 16, MAX_SLOTS);
	for (let i = capacity; i < grown; i++) {
		slotImages.push(null);
		slotGenerations.push(1);
	}
	const slot = capacity;
	capacity = grown;
	slotImages[slot] = image;
	return Result.ok(handleOf(slot));
}

function slotOf(handle: int32): int32 | null {
	if (handle < 1) {
		return null;
	}
	const slot = (handle & 0xffff) - 1;
	if (slot < 0 || slot >= capacity) {
		return null;
	}
	if (slotImages[slot] == null || slotGenerations[slot] != handle >> 16) {
		return null;
	}
	return slot;
}

export function maskImageOf(handle: int32): SvgImage | null {
	const slot = slotOf(handle);
	return slot === null ? null : slotImages[slot];
}

function freeSlot(handle: int32): boolean {
	const slot = slotOf(handle);
	if (slot === null) {
		return false;
	}
	slotImages[slot] = null;
	slotGenerations[slot] =
		slotGenerations[slot] >= MAX_GENERATION ? 0 : slotGenerations[slot] + 1;
	return true;
}

export function maskLive(): int32 {
	let live: int32 = 0;
	for (let i: int32 = 0; i < capacity; i++) {
		if (slotImages[i] != null) {
			live += 1;
		}
	}
	return live;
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
