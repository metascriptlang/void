export enum Truncate {
	None,
	Start,
	Middle,
	End,
}

export struct LineOptions {
	truncate: Truncate;
	hangingIndent: float32;
	forceWidth: float32;
	wordBreak: boolean;
	maxLines: int32;
}

export const PLAIN_LINES: LineOptions = {
	truncate: Truncate.None,
	hangingIndent: 0.0,
	forceWidth: 0.0,
	wordBreak: false,
	maxLines: 0,
};
