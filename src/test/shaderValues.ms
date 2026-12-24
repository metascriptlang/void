import { Mat4x4f, Texture2d, Vec3f, Vec4f, mat4x4f, vec4f } from "../shader/std";
import { within } from "./near";
import { Mat4 } from "../math/math3d";

export function identity(): Mat4x4f {
	return mat4x4f(
		vec4f(1.0, 0.0, 0.0, 0.0), vec4f(0.0, 1.0, 0.0, 0.0),
		vec4f(0.0, 0.0, 1.0, 0.0), vec4f(0.0, 0.0, 0.0, 1.0),
	);
}

export function asMat4x4f(m: Mat4): Mat4x4f {
	return mat4x4f(
		vec4f(m.m11, m.m12, m.m13, m.m14), vec4f(m.m21, m.m22, m.m23, m.m24),
		vec4f(m.m31, m.m32, m.m33, m.m34), vec4f(m.m41, m.m42, m.m43, m.m44),
	);
}

export function none(): Vec4f {
	return vec4f(0.0, 0.0, 0.0, 0.0);
}

export function quadAt(values: Vec<float32>, at: int32): Vec4f {
	return vec4f(values[at], values[at + 1], values[at + 2], values[at + 3]);
}

export function white(): Texture2d {
	return { width: 1, height: 1, texels: [1.0, 1.0, 1.0, 1.0] };
}

export function filled(width: int32, height: int32, texel: Vec4f): Texture2d {
	const texels: float32[] = [];
	for (let i = 0; i < width * height; i++) {
		texels.push(texel.x);
		texels.push(texel.y);
		texels.push(texel.z);
		texels.push(texel.w);
	}
	return { width, height, texels };
}

export function same(a: Vec4f, b: Vec4f): boolean {
	return a.x == b.x && a.y == b.y && a.z == b.z && a.w == b.w;
}

export function near(a: Vec3f, b: Vec3f): boolean {
	return within(a.x, b.x) && within(a.y, b.y) && within(a.z, b.z);
}
