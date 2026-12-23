import {
	constantColor, constantCurve, curveOf, MinMaxCurve, MinMaxGradient, WHITE,
} from "../curve";
import { Range, rising, unitRange, zero } from "./values";

const DEGREE: float32 = 0.017453292519943295;

export struct ColorOverLifetimeModule {
	enabled: boolean;
	color: MinMaxGradient;
}

export function defaults(this typeof ColorOverLifetimeModule): ColorOverLifetimeModule {
	return { enabled: false, color: constantColor(WHITE) };
}

export struct ColorBySpeedModule {
	enabled: boolean;
	color: MinMaxGradient;
	range: Range;
}

export function defaults(this typeof ColorBySpeedModule): ColorBySpeedModule {
	return { enabled: false, color: constantColor(WHITE), range: unitRange() };
}

export struct SizeOverLifetimeModule {
	enabled: boolean;
	separateAxes: boolean;
	x: MinMaxCurve;
	y: MinMaxCurve;
	z: MinMaxCurve;
}

export function defaults(this typeof SizeOverLifetimeModule): SizeOverLifetimeModule {
	return {
		enabled: false, separateAxes: false,
		x: curveOf(1.0, rising()), y: curveOf(1.0, rising()), z: curveOf(1.0, rising()),
	};
}

export struct SizeBySpeedModule {
	enabled: boolean;
	separateAxes: boolean;
	x: MinMaxCurve;
	y: MinMaxCurve;
	z: MinMaxCurve;
	range: Range;
}

export function defaults(this typeof SizeBySpeedModule): SizeBySpeedModule {
	return {
		enabled: false, separateAxes: false,
		x: curveOf(1.0, rising()), y: curveOf(1.0, rising()), z: curveOf(1.0, rising()),
		range: unitRange(),
	};
}

// Angular velocity in radians per second, as Unity stores it.
export struct RotationOverLifetimeModule {
	enabled: boolean;
	separateAxes: boolean;
	x: MinMaxCurve;
	y: MinMaxCurve;
	z: MinMaxCurve;
}

export function defaults(this typeof RotationOverLifetimeModule): RotationOverLifetimeModule {
	return {
		enabled: false, separateAxes: false, x: zero(), y: zero(), z: constantCurve(45.0 * DEGREE),
	};
}

export struct RotationBySpeedModule {
	enabled: boolean;
	separateAxes: boolean;
	x: MinMaxCurve;
	y: MinMaxCurve;
	z: MinMaxCurve;
	range: Range;
}

export function defaults(this typeof RotationBySpeedModule): RotationBySpeedModule {
	return {
		enabled: false, separateAxes: false, x: zero(), y: zero(),
		z: constantCurve(45.0 * DEGREE), range: unitRange(),
	};
}
