export enum SvgStatus {
	NotSvg = -1,
	Unsupported = -2,
	NoSize = -3,
	NoMemory = -4,
	BadHandle = -5,
	BadSize = -6,
	TooLarge = -7,
}

export struct SvgRefusal {
	status: SvgStatus;
	reason: string;
}
