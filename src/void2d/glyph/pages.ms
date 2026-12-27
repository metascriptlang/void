export {
	markDirtyBox,
	pageKindName,
	tileOutside,
	validPage,
	void2dGlyphPageBytes,
	void2dGlyphPageClear,
	void2dGlyphPageClearBox,
	void2dGlyphPageCount,
	void2dGlyphPageCreate,
	void2dGlyphPageGeneration,
	void2dGlyphPageHeight,
	void2dGlyphPageImage,
	void2dGlyphPageKind,
	void2dGlyphPageKindBuilt,
	void2dGlyphPageLiveCount,
	void2dGlyphPageRelease,
	void2dGlyphPageSize,
	void2dGlyphPageTakeUpload,
	void2dGlyphPageUploadBox,
	void2dGlyphPageUsedRows,
	void2dGlyphPagesMarkDirty,
} from "./pages/table";
export { void2dGlyphRasterize } from "./pages/rasterize";
export { void2dGlyphPageBlitMask, void2dGlyphPageTexel } from "./pages/texels";

when (voidColourEmoji) {
	export {
		rgbaTexelAt,
		void2dGlyphPageBlitRgba,
		void2dGlyphPageTexelRgba,
		writeRgbaTile,
	} from "./pages/texels";
}
