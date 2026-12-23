export enum AtlasError {
	TooLarge,
	Full,
	KindNotBuilt,
	VariantOutOfRange,
	SdfCubicOutline,
	SdfBadHandle,
	SdfWrongPageKind,
	SdfOutsidePage,
	SdfBoxMismatch,
	SdfNoMemory,
	MaskBadHandle,
	MaskWrongPageKind,
	MaskOutsidePage,
	MaskBadShape,

	ColourRefused,
	OutlineTooWide,
	OutlineBadHandle,
	OutlineWrongPageKind,
	OutlineOutsidePage,
	OutlineBoxMismatch,
	OutlineNoMemory,
	OutlineFaceRefused,
	CoverageBadHandle,
	CoverageWrongPageKind,
	CoverageOutsidePage,
	CoverageBoxMismatch,
	ColourNoMemory,
}

export function transientRefusal(error: AtlasError): boolean {
	return error == AtlasError.Full || error == AtlasError.SdfNoMemory ||
		error == AtlasError.OutlineNoMemory || error == AtlasError.ColourNoMemory;
}

test "only capacity and allocation failures are transient glyph refusals" {
	assert transientRefusal(AtlasError.Full);
	assert transientRefusal(AtlasError.SdfNoMemory);
	assert transientRefusal(AtlasError.OutlineNoMemory);
	assert transientRefusal(AtlasError.ColourNoMemory);
	assert !transientRefusal(AtlasError.TooLarge);
	assert !transientRefusal(AtlasError.KindNotBuilt);
	assert !transientRefusal(AtlasError.VariantOutOfRange);
	assert !transientRefusal(AtlasError.SdfCubicOutline);
	assert !transientRefusal(AtlasError.ColourRefused);
	assert !transientRefusal(AtlasError.OutlineTooWide);
	assert !transientRefusal(AtlasError.CoverageBadHandle);
}
