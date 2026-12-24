// Port of h3d.pass.PassList: the draw items one renderer pass draws, in drawing order.
//
// Heaps links PassObjects into a list that `filter` splits and `sort` reorders in place. Here
// a list holds indices into the frame's Span<DrawItem>: `collectVisible` keeps the items whose
// material is in the list's phase, in item order, `sortByMaterial` orders them as SortByMaterial
// does, by Pass.layer, then the item's render order, then its pipeline and texture, then its
// material, mesh and range, and `sortBackToFront` reorders them the way Renderer.depthSort does
// for the "alpha" pass. Each sort builds its keys per item and merge-sorts positions by them, so
// equal keys keep their order. The storage grows only when the item count does (a structural
// change), so a frame allocates nothing.

export { stageBinnedRows, cutBinnedRows, cutBinnedIndices, drawPassList } from "./passList/draw";
export { ListPart, PassList, forPhase } from "./passList/list";
export {
	CasterSet,
	collectCasters,
	filterFrustum,
	filterFrustumInto,
	collectVisible,
	collectVisibleCulled,
} from "./passList/collect";
export {
	sortBackToFront,
	sortByLayer,
	sortCasters,
	sortByMaterial,
	sortByBins,
} from "./passList/sort";
