import {
	AlphaKey, AnimationCurve, ColorKey, CurveKey, CurveMode, Gradient, GradientKind, GradientMode,
	MAX_GRADIENT_KEYS, MinMaxCurve, MinMaxGradient, ParticleColor, ParticleColorSpace, rgbaColor,
	WeightedMode,
} from "../curve";
import { PrefabError, PrefabErrorKind } from "./error";
import { Place } from "./place";

const GRADIENT_TIME: float32 = 65535.0;
const ONE_THIRD: float32 = (1.0 / 3.0) as float32;
const CLAMP: int32 = 2;

function curveKey(item: Place): Result<CurveKey, PrefabError> {
	const mode: WeightedMode = (try item.oneOf("weightedMode", 4)) as WeightedMode;
	const inWeight: float32 = try item.number("inWeight");
	const outWeight: float32 = try item.number("outWeight");
	const readsIn: boolean = mode == WeightedMode.In || mode == WeightedMode.Both;
	const readsOut: boolean = mode == WeightedMode.Out || mode == WeightedMode.Both;
	return Result.ok({
		time: try item.number("time"),
		value: try item.number("value"),
		inSlope: try item.number("inSlope"),
		outSlope: try item.number("outSlope"),
		weightedMode: mode,
		inWeight: readsIn ? inWeight : ONE_THIRD,
		outWeight: readsOut ? outWeight : ONE_THIRD,
	});
}

function animationCurve(this at: Place, key: string): Result<AnimationCurve, PrefabError> {
	const c: Place = try at.field(key);
	let keys: Vec<CurveKey> = [];
	for (const item of try c.items("m_Curve")) { keys.push(try curveKey(item)); }
	for (const infinity of ["m_PreInfinity", "m_PostInfinity"]) {
		if ((try c.integer(infinity)) != CLAMP) {
			return Result.err(c.unsupported(infinity, "only Clamp is read"));
		}
	}
	return Result.ok({ keys });
}

export function curve(this at: Place, key: string): Result<MinMaxCurve, PrefabError> {
	const c: Place = try at.field(key);
	return Result.ok({
		mode: (try c.oneOf("minMaxState", 4)) as CurveMode,
		scalar: try c.number("scalar"),
		minScalar: try c.number("minScalar"),
		maxCurve: try c.animationCurve("maxCurve"),
		minCurve: try c.animationCurve("minCurve"),
	});
}

function checkKeyCount(g: Place, key: string, count: int32): Result<void, PrefabError> {
	if (count < 1 || count > MAX_GRADIENT_KEYS) {
		return Result.err(g.errorAt(key, PrefabErrorKind.BadNumber, count.toString()));
	}
	return Result.ok(null);
}

function plainGradient(this at: Place, key: string): Result<Gradient, PrefabError> {
	const g: Place = try at.field(key);
	const mode: GradientMode = (try g.oneOf("m_Mode", 3)) as GradientMode;
	// -1 is Unity's "project colour space", which a prefab does not carry.
	const space: int32 = try g.integer("m_ColorSpace");
	if (space < -1 || space > 1) {
		return Result.err(g.errorAt("m_ColorSpace", PrefabErrorKind.BadEnum, space.toString()));
	}
	const colorCount: int32 = try g.integer("m_NumColorKeys");
	const alphaCount: int32 = try g.integer("m_NumAlphaKeys");
	try checkKeyCount(g, "m_NumColorKeys", colorCount);
	try checkKeyCount(g, "m_NumAlphaKeys", alphaCount);
	let colorKeys: Vec<ColorKey> = [];
	for (let i = 0; i < colorCount; i++) {
		const c: ParticleColor = try g.color(`key${i}`);
		const time: float32 = try g.number(`ctime${i}`);
		colorKeys.push({ color: rgbaColor(c.r, c.g, c.b, 1.0), time: time / GRADIENT_TIME });
	}
	let alphaKeys: Vec<AlphaKey> = [];
	for (let i = 0; i < alphaCount; i++) {
		const c: ParticleColor = try g.color(`key${i}`);
		const time: float32 = try g.number(`atime${i}`);
		alphaKeys.push({ alpha: c.a, time: time / GRADIENT_TIME });
	}
	const colorSpace: ParticleColorSpace = space == 1
		? ParticleColorSpace.Linear
		: ParticleColorSpace.Gamma;
	return Result.ok({ colorKeys, alphaKeys, mode, colorSpace });
}

export function gradient(this at: Place, key: string): Result<MinMaxGradient, PrefabError> {
	const c: Place = try at.field(key);
	return Result.ok({
		mode: (try c.oneOf("minMaxState", 5)) as GradientKind,
		minColor: try c.color("minColor"),
		maxColor: try c.color("maxColor"),
		maxGradient: try c.plainGradient("maxGradient"),
		minGradient: try c.plainGradient("minGradient"),
	});
}
