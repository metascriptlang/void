import {
	Vec2f,
	Vec3f,
	Vec4f,
	abs,
	floor,
	le,
	max,
	mix,
	pow,
	select,
	sign,
	vec3f,
	vec4f,
} from "../../shader/std";

export function srgbToLinear(c: Vec3f): Vec3f {
	const lo = c / 12.92;
	const hi = pow((c + vec3f(0.055)) / 1.055, vec3f(2.4));
	return select(hi, lo, le(c, vec3f(0.04045)));
}

export function linearToSrgb(c: Vec3f): Vec3f {
	const lo = c * 12.92;
	const hi = vec3f(1.055) * pow(max(c, vec3f(0.0)), vec3f(1.0 / 2.4)) - vec3f(0.055);
	return select(hi, lo, le(c, vec3f(0.0031308)));
}

export function linearToOklab(c: Vec3f): Vec3f {
	let lms = vec3f(
		0.4122214708 * c.x + 0.5363325363 * c.y + 0.0514459929 * c.z,
		0.2119034982 * c.x + 0.6806995451 * c.y + 0.1073969566 * c.z,
		0.0883024619 * c.x + 0.2817188376 * c.y + 0.6299787005 * c.z,
	);
	lms = sign(lms) * pow(abs(lms), vec3f(1.0 / 3.0));
	return vec3f(
		0.2104542553 * lms.x + 0.7936177850 * lms.y - 0.0040720468 * lms.z,
		1.9779984951 * lms.x - 2.4285922050 * lms.y + 0.4505937099 * lms.z,
		0.0259040371 * lms.x + 0.7827717662 * lms.y - 0.8086757660 * lms.z,
	);
}

export function oklabToLinear(c: Vec3f): Vec3f {
	let lms = vec3f(
		c.x + 0.3963377774 * c.y + 0.2158037573 * c.z,
		c.x - 0.1055613458 * c.y - 0.0638541728 * c.z,
		c.x - 0.0894841775 * c.y - 1.2914855480 * c.z,
	);
	lms = lms * lms * lms;
	return vec3f(
		4.0767416621 * lms.x - 3.3077115913 * lms.y + 0.2309699292 * lms.z,
		-1.2684380046 * lms.x + 2.6097574011 * lms.y - 0.3413193965 * lms.z,
		-0.0041960863 * lms.x - 0.7034186147 * lms.y + 1.7076147010 * lms.z,
	);
}

export function mixColorSpace(a: Vec4f, b: Vec4f, t: float32, oklab: boolean): Vec4f {
	let rgb = vec3f(0.0);
	if (oklab) {
		const la = linearToOklab(srgbToLinear(a.xyz));
		const lb = linearToOklab(srgbToLinear(b.xyz));
		rgb = linearToSrgb(oklabToLinear(mix(la, lb, t)));
	} else {
		rgb = mix(a.xyz, b.xyz, t);
	}
	return vec4f(rgb, mix(a.w, b.w, t));
}

export function bayer4(pixel: Vec2f): float32 {
	const x = (floor(pixel.x) as int32) & 3;
	const y = (floor(pixel.y) as int32) & 3;
	if (y == 0) {
		if (x == 0) { return 0.0; }
		if (x == 1) { return 8.0; }
		if (x == 2) { return 2.0; }
		return 10.0;
	}
	if (y == 1) {
		if (x == 0) { return 12.0; }
		if (x == 1) { return 4.0; }
		if (x == 2) { return 14.0; }
		return 6.0;
	}
	if (y == 2) {
		if (x == 0) { return 3.0; }
		if (x == 1) { return 11.0; }
		if (x == 2) { return 1.0; }
		return 9.0;
	}
	if (x == 0) { return 15.0; }
	if (x == 1) { return 7.0; }
	if (x == 2) { return 13.0; }
	return 5.0;
}

// GPUI's alpha amplitude (1.5/255, shaders.wgsl:478 @a923622) scaled by the transparency: an opaque
// fill stays opaque and a clear one clear. A premultiplied offset cancels over a light backdrop.
export function ditherColor(c: Vec4f, pixel: Vec2f): Vec4f {
	if (c.w <= 0.0) {
		return c;
	}
	const noise = (bayer4(pixel) - 7.5) / (16.0 * 255.0);
	return max(vec4f(c.xyz + vec3f(noise), c.w + 3.0 * noise * (1.0 - c.w)), vec4f(0.0));
}

export function overCoverage(a: Vec4f, b: Vec4f, coverage: float32): Vec4f {
	const alpha = a.w * coverage + b.w * (1.0 - coverage);
	const rgb = a.xyz * (a.w * coverage) + b.xyz * (b.w * (1.0 - coverage));
	return vec4f(alpha > 0.0 ? rgb / alpha : vec3f(0.0), alpha);
}
