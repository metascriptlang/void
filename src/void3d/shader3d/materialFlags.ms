import { Vec3f, fract } from "../../shader/std";

// h3d.shader.FlipBackFaceNormal, on when the material says so (glTF doubleSided).
// `flags` is the float at MATERIAL_DOUBLE_SIDED: 1 for double sided, plus MATERIAL_SOLID.
export function facingNormal(normal: Vec3f, flags: float32, frontFacing: boolean): Vec3f {
	return faceOf(flags, frontFacing) < 0.0 ? -normal : normal;
}

export function faceOf(flags: float32, frontFacing: boolean): float32 {
	return fract(flags * 0.5) > 0.25 && !frontFacing ? -1.0 : 1.0;
}

// The alpha a surface writes: 1 for a solid one, whatever its texture holds (Bevy
// pbr_functions.wesl alpha_discard; Babylon pbrBlockAlbedoOpacity.fx:98-109).
export function writtenAlpha(flags: float32, alpha: float32): float32 {
	return fract(flags * 0.25) > 0.375 ? 1.0 : alpha;
}

export function unfogged(flags: float32): boolean {
	return flags > 3.5;
}
