export { cellMatrix, cellBounds } from "./render/tiles";
export { segmentBox } from "./render/marks";
export { snappedShift, refreshScopes } from "./render/scopes";
export { getBounds } from "./render/bounds";
export { acquireFrameTarget, renderTargetsAlive, closeContextTargets } from "./render/targetPool";
export { blurTargetPooled } from "./render/filterStep";
export { draw } from "./render/walk";
export { drawOrder, spliceOrder } from "./render/scan";
export { sync, syncOrder, syncShown } from "./render/sync";
export { patchOrder } from "./render/patch";
export { viewTransform, hitTest, hitTestIn } from "./render/hit";
export {
	textLayout, textWidth, textHeight, calcTextWidth, splitText, textStatus, xForIndex, indexAt,
	characterAt, textBox, lineBoxAt,
} from "./render/textQueries";
