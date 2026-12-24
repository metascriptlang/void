import { computeY } from "../stbCommon";
import { JpegDecoder } from "./decoder";
import { Plane, sample } from "./resample";

// A reduced-precision YCbCr-to-RGB, so the SIMD and scalar kernels agree.
function ycbcrToRgbRow(
	out: Span<uint8>, y: Plane, cb: Plane, cr: Plane, count: int32, step: int32,
): void {
	let o: int32 = 0;
	for (let i: int32 = 0; i < count; i++) {
		const yFixed = (y.sample(i) << 20) + (1 << 19);
		const crv = cr.sample(i) - 128;
		const cbv = cb.sample(i) - 128;
		let r = yFixed + crv * 1470208;
		let g = yFixed + (crv * -748800) + ((cbv * -360960) & -65536);
		let b = yFixed + cbv * 1858048;
		r = r >> 20;
		g = g >> 20;
		b = b >> 20;
		if (r < 0) { r = 0; } else if (r > 255) { r = 255; }
		if (g < 0) { g = 0; } else if (g > 255) { g = 255; }
		if (b < 0) { b = 0; } else if (b > 255) { b = 255; }
		out[o] = r as uint8;
		out[o + 1] = g as uint8;
		out[o + 2] = b as uint8;
		if (step == 4) { out[o + 3] = 255; }
		o += step;
	}
}

// Fast 0..255 * 0..255 => 0..255 rounded multiplication.
function blinn8x8(x: int32, y: int32): int32 {
	const t = x * y + 128;
	return (t + (t >> 8)) >> 8;
}

// How the components of a picture make its colours; the Adobe segment tells the two of four apart.
export enum Colours {
	Grey,
	Rgb,
	Ycc,
	Cmyk,
	Ycck,
}

export function coloursOf(this j: JpegDecoder): Colours {
	if (j.imgN == 1) { return Colours.Grey; }
	if (j.imgN == 4) {
		return match (j.app14ColorTransform) {
			0 => Colours.Cmyk,
			2 => Colours.Ycck,
			_ => Colours.Ycc,
		};
	}
	return j.rgb == 3 || (j.app14ColorTransform == 0 && !j.jfif) ? Colours.Rgb : Colours.Ycc;
}

function rgbRow(
	out: Span<uint8>, red: Plane, green: Plane, blue: Plane, count: int32, step: int32,
): void {
	let o: int32 = 0;
	for (let i: int32 = 0; i < count; i++) {
		out[o] = red.sample(i) as uint8;
		out[o + 1] = green.sample(i) as uint8;
		out[o + 2] = blue.sample(i) as uint8;
		if (step == 4) { out[o + 3] = 255; }
		o += step;
	}
}

function cmykRow(out: Span<uint8>, rows: Plane[], count: int32, step: int32): void {
	const cyan = rows[0];
	const magenta = rows[1];
	const yellow = rows[2];
	const black = rows[3];
	let o: int32 = 0;
	for (let i: int32 = 0; i < count; i++) {
		const k = black.sample(i);
		out[o] = blinn8x8(cyan.sample(i), k) as uint8;
		out[o + 1] = blinn8x8(magenta.sample(i), k) as uint8;
		out[o + 2] = blinn8x8(yellow.sample(i), k) as uint8;
		if (step == 4) { out[o + 3] = 255; }
		o += step;
	}
}

// Turns the inks YCbCr gave into colours, darkened by the black plane.
function invertByBlack(out: Span<uint8>, black: Plane, count: int32, step: int32): void {
	let o: int32 = 0;
	for (let i: int32 = 0; i < count; i++) {
		const k = black.sample(i);
		out[o] = blinn8x8(255 - (out[o] as int32), k) as uint8;
		out[o + 1] = blinn8x8(255 - (out[o + 1] as int32), k) as uint8;
		out[o + 2] = blinn8x8(255 - (out[o + 2] as int32), k) as uint8;
		o += step;
	}
}

// A row of texels of `n` channels, 3 or 4.
export function colourRow(
	out: Span<uint8>, colours: Colours, rows: Plane[], width: int32, n: int32,
): void {
	match (colours) {
		Colours.Ycc => ycbcrToRgbRow(out, rows[0], rows[1], rows[2], width, n),
		Colours.Ycck => {
			ycbcrToRgbRow(out, rows[0], rows[1], rows[2], width, n);
			invertByBlack(out, rows[3], width, n);
		},
		Colours.Cmyk => cmykRow(out, rows, width, n),
		Colours.Rgb => rgbRow(out, rows[0], rows[1], rows[2], width, n),
		Colours.Grey => rgbRow(out, rows[0], rows[0], rows[0], width, n),
	}
}

function lumaAt(colours: Colours, rows: Plane[], i: int32): int32 {
	const first = rows[0].sample(i);
	return match (colours) {
		Colours.Rgb => computeY(first, rows[1].sample(i), rows[2].sample(i)),
		Colours.Cmyk => {
			const k = rows[3].sample(i);
			const green = blinn8x8(rows[1].sample(i), k);
			computeY(blinn8x8(first, k), green, blinn8x8(rows[2].sample(i), k))
		},
		Colours.Ycck => blinn8x8(255 - first, rows[3].sample(i)),
		Colours.Grey | Colours.Ycc => first,
	};
}

// A row of grey, or of grey and alpha when `n` is 2.
export function lumaRow(
	out: Span<uint8>, colours: Colours, rows: Plane[], width: int32, n: int32,
): void {
	for (let i: int32 = 0; i < width; i++) {
		out[i * n] = lumaAt(colours, rows, i) as uint8;
		if (n == 2) { out[i * 2 + 1] = 255; }
	}
}
