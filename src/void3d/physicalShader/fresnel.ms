import { Vec3f, clamp, cos, exp, exp2, max, mix, smoothstep, sqrt, vec3f } from "../../shader/std";
import { PI, squared } from "./scalars";

// common.glsl.js F_Schlick.
function schlickWeight(vh: float32): float32 {
	return exp2((-5.55473 * vh - 6.98316) * vh);
}

export function schlick(f0: Vec3f, f90: float32, vh: float32): Vec3f {
	const weight = schlickWeight(vh);
	return f0 * (1.0 - weight) + vec3f(f90 * weight);
}

// iridescence_fragment.glsl.js: Belcour and Barla's thin film, evaluated in Fourier space.
function spectralSensitivity(difference: float32, shift: Vec3f): Vec3f {
	const phase = 2.0 * PI * difference * 1.0e-9;
	const position = vec3f(1.6810e+06, 1.7953e+06, 2.2084e+06);
	const variance = vec3f(4.3278e+09, 9.3046e+09, 6.6121e+09);
	const value = vec3f(5.4856e-13, 4.4201e-13, 5.2481e-13);
	const falloff = vec3f(exp(-(phase * phase) * variance.x), exp(-(phase * phase) * variance.y),
		exp(-(phase * phase) * variance.z));
	const wave = vec3f(cos(position.x * phase + shift.x), cos(position.y * phase + shift.y),
		cos(position.z * phase + shift.z));
	const amplitude = vec3f(sqrt(2.0 * PI * variance.x), sqrt(2.0 * PI * variance.y),
		sqrt(2.0 * PI * variance.z));
	const second = 9.7470e-14 * sqrt(2.0 * PI * 4.5282e+09) * cos(2.2399e+06 * phase + shift.x) *
		exp(-4.5282e+09 * (phase * phase));
	const xyz = (value * amplitude * wave * falloff + vec3f(second, 0.0, 0.0)) / 1.0685e-7;
	return vec3f(
		3.2404542 * xyz.x - 1.5371385 * xyz.y - 0.4985314 * xyz.z,
		-0.9692660 * xyz.x + 1.8760108 * xyz.y + 0.0415560 * xyz.z,
		0.0556434 * xyz.x - 0.2040259 * xyz.y + 1.0572252 * xyz.z,
	);
}

export function filmFresnel(
	filmIor: float32, cosTheta1: float32, thickness: float32, baseF0: Vec3f,
): Vec3f {
	const ior = mix(1.0, filmIor, smoothstep(0.0, 0.03, thickness));
	const cosTheta2Squared = 1.0 - squared(1.0 / ior) * (1.0 - squared(cosTheta1));
	if (cosTheta2Squared < 0.0) {
		return vec3f(1.0);
	}
	const cosTheta2 = sqrt(cosTheta2Squared);
	const r0 = squared((ior - 1.0) / (ior + 1.0));
	const weight1 = schlickWeight(cosTheta1);
	const r12 = r0 * (1.0 - weight1) + weight1;
	const t121 = 1.0 - r12;
	const phi21: float32 = ior < 1.0 ? 0.0 : PI;
	const f0 = clamp(baseF0, vec3f(0.0), vec3f(0.9999));
	const rootF0 = vec3f(sqrt(f0.x), sqrt(f0.y), sqrt(f0.z));
	const baseIor = (vec3f(1.0) + rootF0) / (vec3f(1.0) - rootF0);
	const step1 = (baseIor - vec3f(ior)) / (baseIor + vec3f(ior));
	const r23 = schlick(step1 * step1, 1.0, cosTheta2);
	const phi23 = vec3f(
		baseIor.x < ior ? PI : 0.0, baseIor.y < ior ? PI : 0.0, baseIor.z < ior ? PI : 0.0,
	);
	const difference = 2.0 * ior * thickness * cosTheta2;
	const phi = vec3f(phi21) + phi23;
	const r123 = clamp(r12 * r23, vec3f(1.0e-5), vec3f(0.9999));
	const root123 = vec3f(sqrt(r123.x), sqrt(r123.y), sqrt(r123.z));
	const rs = squared(t121) * r23 / (vec3f(1.0) - r123);
	const c0 = vec3f(r12) + rs;
	const c1 = (rs - vec3f(t121)) * root123;
	const c2 = c1 * root123;
	const reflected = c0 + c1 * 2.0 * spectralSensitivity(difference, phi) +
		c2 * 2.0 * spectralSensitivity(2.0 * difference, 2.0 * phi);
	return max(reflected, vec3f(0.0));
}

// lights_physical_pars_fragment.glsl.js Schlick_to_F0.
export function f0OfSchlick(f: Vec3f, f90: float32, vh: float32): Vec3f {
	const x = clamp(1.0 - vh, 0.0, 1.0);
	const x5 = clamp(x * squared(x * x), 0.0, 0.9999);
	return (f - vec3f(f90 * x5)) / (1.0 - x5);
}
