export enum FillRule {
	EvenOdd,
	NonZero,
}

export const DEFAULT_FILL_RULE: FillRule = FillRule.EvenOdd;

export function isIn(rule: FillRule, windingNumber: int32): boolean {
	return match (rule) {
		FillRule.EvenOdd => windingNumber % 2 != 0,
		FillRule.NonZero => windingNumber != 0,
	};
}
