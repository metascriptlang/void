// Void 3D math — port of h3d.Vector / h3d.Matrix / h3d.Quat, the subset void3d uses.
//
// Heaps conventions are kept as-is:
// - row vectors: a point transforms as `p * m`, and `a * b` applies `a` first, then `b`,
//   so a world matrix is `local * parent` (h3d.scene.Object.calcAbsPos);
// - translation lives in m41/m42/m43;
// - the 16 fields in declaration order are the upload order: GLSL reads them column-major,
//   which is the transpose, so `uniformMatrix * vec4(p, 1.0)` equals `p * m` here.

export {
	EPSILON, Vec3, Vec4, Quat, vec3, vec4, identityQuat, scaled, dot, cross, lengthSquared, length,
	normalized, lerp, reflected,
} from "./math3d/vector";
export {
	Mat4, zeroMatrix, identity, translation, scaling, rotationX, rotationY, rotationZ,
	rotationEuler, multiplyAffine, withReversedDepth, transposed, position, writeTo,
	transformDirection, project,
} from "./math3d/mat4";
export { determinant3x3, inverse, inverseAffine, normalMatrix } from "./math3d/inverse";
export {
	axisAngle, eulerQuat, quatOfRotation, quatBetween, conjugate, toMatrix, nlerp, slerp, pow,
	direction, rightAxis, upAxis,
} from "./math3d/quat";
export {
	Transform, DecomposeError, composeTransform, decomposed, eulerAngles, lookAtX, directionQuat,
	normalQuat,
} from "./math3d/transform";
export {
	ColorGain, ColorAdjust, colorSaturated, colorHueShifted, colorContrasted, colorLightened,
	colorGained, colorAdjusted,
} from "./math3d/colorMatrix";
export {
	srgbToLinear, linearToSrgb, hslToRgb, rgbToHsl, rgbToHsv,
} from "./math3d/colorSpace";
