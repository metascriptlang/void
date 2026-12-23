import { AnimationCurve, constantCurve, key, linearCurve, MinMaxCurve } from "../curve";

export struct Range {
	min: float32;
	max: float32;
}

export function zero(): MinMaxCurve {
	return constantCurve(0.0);
}

export function one(): MinMaxCurve {
	return constantCurve(1.0);
}

export function unitRange(): Range {
	return { min: 0.0, max: 1.0 };
}

export function rising(): AnimationCurve {
	return linearCurve([key(0.0, 0.0), key(1.0, 1.0)]);
}
