export enum FontStyle { Normal, Italic }

export enum SizeAdjust { None, IcWidth, ExHeight, CapHeight, LineHeight }

export struct FontFeature {
	tag: string;
	value: int32;
}

export struct Font {
	family: string;
	weight: int32;
	style: FontStyle;
	features: FontFeature[];
	fallbacks: string[];
	sizeAdjust: SizeAdjust;
}

export struct FaceQuery {
	codepoint: int32;
	presentation: Presentation;
	weight: int32;
	style: FontStyle;
}

export struct FaceCandidate {
	path: string;
	index: int32;
}

export type FaceResolver = (query: FaceQuery) => FaceCandidate[];

export enum FontError {
	NoFamily,
	NoFallbackFamily,
	NeedsShaper,
	NotLoaded,
	BadFeatureTag,
	NameHeld,
}

export enum Presentation {
	Default,
	Text,
	Emoji,
	Any,
}

export struct CodepointFace {
	face: int32;
	scale: float32;
}
