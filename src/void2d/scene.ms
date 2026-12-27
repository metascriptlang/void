export { designFold, sceneViewMatrix } from "./scene/viewMatrix";
export {
	addView, setViewport, setClipViewport, setScaleMode, setLayers, showAllLayers, viewAt,
	screenToScene, sceneToScreen,
} from "./scene/views";
export { create, add, close, releaseGpu, isClosed } from "./scene/lifetime";
export { tick, nextChangeSeconds } from "./scene/clock";
export { isDirty, paint } from "./scene/paint";
export {
	present, presentAt, prepare, setSkipsHidden, beginScreen, drawScreen, paintedSlots, drawScreenUntil, drawTarget,
} from "./scene/present";
