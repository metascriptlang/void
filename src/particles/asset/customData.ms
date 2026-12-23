import { constantColor, MinMaxCurve, MinMaxGradient, WHITE } from "../curve";
import { zero } from "./values";

export enum CustomDataMode {
	Disabled,
	Vector,
	Color,
}

export struct CustomDataStream {
	mode: CustomDataMode;
	vectorComponentCount: int32;
	x: MinMaxCurve;
	y: MinMaxCurve;
	z: MinMaxCurve;
	w: MinMaxCurve;
	color: MinMaxGradient;
}

function disabledStream(): CustomDataStream {
	return {
		mode: CustomDataMode.Disabled, vectorComponentCount: 4,
		x: zero(), y: zero(), z: zero(), w: zero(), color: constantColor(WHITE),
	};
}

export struct CustomDataModule {
	enabled: boolean;
	first: CustomDataStream;
	second: CustomDataStream;
}

export function defaults(this typeof CustomDataModule): CustomDataModule {
	return { enabled: false, first: disabledStream(), second: disabledStream() };
}
