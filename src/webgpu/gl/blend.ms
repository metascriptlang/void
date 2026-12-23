import { GL_FUNC_ADD, GL_ONE, GL_ZERO } from "./constants";

export struct BlendState {
	enabled: boolean;
	sourceColor: int32;
	destinationColor: int32;
	sourceAlpha: int32;
	destinationAlpha: int32;
	operationColor: int32;
	operationAlpha: int32;
}

@inline export function sameFactors(this a: BlendState, b: BlendState): boolean {
	return a.sourceColor == b.sourceColor &&
		a.destinationColor == b.destinationColor &&
		a.sourceAlpha == b.sourceAlpha &&
		a.destinationAlpha == b.destinationAlpha;
}

@inline export function sameOperations(this a: BlendState, b: BlendState): boolean {
	return a.operationColor == b.operationColor && a.operationAlpha == b.operationAlpha;
}

export function defaultBlend(): BlendState {
	return {
		enabled: false,
		sourceColor: GL_ONE,
		destinationColor: GL_ZERO,
		sourceAlpha: GL_ONE,
		destinationAlpha: GL_ZERO,
		operationColor: GL_FUNC_ADD,
		operationAlpha: GL_FUNC_ADD,
	};
}
