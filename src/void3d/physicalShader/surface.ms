import { Vec3f } from "../../shader/std";

// PhysicalMaterial of lights_physical_pars_fragment.glsl.js, with what every light reads of the
// view.
export struct PhysicalSurface {
	normal: Vec3f;
	eye: Vec3f;
	albedo: Vec3f;
	diffuse: Vec3f;
	metalness: float32;
	roughness: float32;
	dielectric: Vec3f;
	blended: Vec3f;
	f90: float32;
	compensation: Vec3f;
	coatNormal: Vec3f;
	coat: float32;
	coatRoughness: float32;
	sheenColor: Vec3f;
	sheenRoughness: float32;
	film: float32;
	filmF: Vec3f;
	filmDielectricF0: Vec3f;
	filmMetalF0: Vec3f;
	alphaT: float32;
	along: Vec3f;
	across: Vec3f;
	anisotropy: float32;
	retro: float32;
	through: float32;
	throughColor: Vec3f;
	transmission: float32;
}

// The light under the clearcoat, and the clearcoat's own.
export struct PhysicalLight {
	under: Vec3f;
	coat: Vec3f;
}
