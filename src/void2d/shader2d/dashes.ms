import { Vec2f, Vec4f, abs, atan2, clamp, floor, max, min, vec2f, vec4f } from "../../shader/std";
import { floorMod } from "./pattern";
import { cornerRadius, coverageFromDistance } from "./shapes";

export function cornerDashVelocity(first: float32, second: float32): float32 {
	if (first == 0.0) {
		return second;
	}
	if (second == 0.0) {
		return first;
	}
	return min(first, second);
}

export function dashAlpha(
	t: float32,
	period: float32,
	dashLength: float32,
	velocity: float32,
	aa: float32,
): float32 {
	if (velocity <= 0.0) {
		return 0.0;
	}
	const halfPeriod = period * 0.5;
	const halfLength = dashLength * 0.5;
	const centered = floorMod(t + halfPeriod - halfLength, period) - halfPeriod;
	return coverageFromDistance((abs(centered) - halfLength) / velocity, aa);
}

export function dashedBorderAlpha(
	p: Vec2f,
	half: Vec2f,
	rawRadii: Vec4f,
	borders: Vec4f,
	aa: float32,
): float32 {
	const radii = clamp(rawRadii, vec4f(0.0), vec4f(min(half.x, half.y)));
	const size = half * 2.0;
	const point = p + half;
	const radius = cornerRadius(p, radii);
	const cornerDelta = abs(p) - (half - vec2f(radius));
	const unrounded = radii.x == 0.0 && radii.y == 0.0 && radii.z == 0.0 && radii.w == 0.0;
	const horizontal = cornerDelta.x < cornerDelta.y;
	const dashLength: float32 = 2.0 / 3.0;
	let velocity: float32 = 0.0;
	let t: float32 = 0.0;
	let maxT: float32 = 0.0;
	let noBorder = false;
	if (unrounded) {
		const width = horizontal ? max(borders.y, borders.w) : max(borders.x, borders.z);
		noBorder = width <= 0.0;
		if (!noBorder) {
			velocity = 1.0 / (3.0 * width);
			t = (horizontal ? point.x : point.y) * velocity;
			maxT = (horizontal ? size.x : size.y) * velocity - dashLength;
		}
	} else {
		const dvT: float32 = borders.y > 0.0 ? 1.0 / (3.0 * borders.y) : 0.0;
		const dvR: float32 = borders.z > 0.0 ? 1.0 / (3.0 * borders.z) : 0.0;
		const dvB: float32 = borders.w > 0.0 ? 1.0 / (3.0 * borders.w) : 0.0;
		const dvL: float32 = borders.x > 0.0 ? 1.0 / (3.0 * borders.x) : 0.0;
		const sT = (size.x - radii.x - radii.y) * dvT;
		const sR = (size.y - radii.y - radii.z) * dvR;
		const sB = (size.x - radii.z - radii.w) * dvB;
		const sL = (size.y - radii.w - radii.x) * dvL;
		const cvTR = cornerDashVelocity(dvT, dvR);
		const cvBR = cornerDashVelocity(dvB, dvR);
		const cvBL = cornerDashVelocity(dvB, dvL);
		const cvTL = cornerDashVelocity(dvT, dvL);
		const quarterPi: float32 = 1.5707963267948966;
		const cTR = radii.y * quarterPi * cvTR;
		const cBR = radii.z * quarterPi * cvBR;
		const cBL = radii.w * quarterPi * cvBL;
		const cTL = radii.x * quarterPi * cvTL;
		const uptoTR = sT;
		const uptoR = uptoTR + cTR;
		const uptoBR = uptoR + sR;
		const uptoB = uptoBR + cBR;
		const uptoBL = uptoB + sB;
		const uptoL = uptoBL + cBL;
		const uptoTL = uptoL + sL;
		maxT = uptoTL + cTL;
		if (cornerDelta.x > 0.0 && cornerDelta.y > 0.0) {
			const angle = atan2(cornerDelta.y, cornerDelta.x);
			if (p.x >= 0.0) {
				if (p.y < 0.0) {
					velocity = cvTR;
					t = uptoR - angle * radii.y * velocity;
				} else {
					velocity = cvBR;
					t = uptoBR + angle * radii.z * velocity;
				}
			} else {
				if (p.y >= 0.0) {
					velocity = cvBL;
					t = uptoL - angle * radii.w * velocity;
				} else {
					velocity = cvTL;
					t = uptoTL + angle * radii.x * velocity;
				}
			}
		} else if (horizontal) {
			if (p.y < 0.0) {
				velocity = dvT;
				t = (point.x - radii.x) * velocity;
			} else {
				velocity = dvB;
				t = uptoBL - (point.x - radii.w) * velocity;
			}
		} else {
			if (p.x < 0.0) {
				velocity = dvL;
				t = uptoTL - (point.y - radii.x) * velocity;
			} else {
				velocity = dvR;
				t = uptoR + (point.y - radii.y) * velocity;
			}
		}
	}
	let alpha: float32 = 1.0;
	if (noBorder) {
		alpha = 0.0;
	} else if (maxT >= 1.0) {
		alpha = dashAlpha(t, maxT / floor(maxT), dashLength, velocity, aa);
	} else if (unrounded && maxT - dashLength > 0.0) {
		alpha = dashAlpha(t, maxT, dashLength, velocity, aa);
	}
	return alpha;
}
