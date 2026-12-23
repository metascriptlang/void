// How the GPU target's particles reach a draw stream (void3d/draw.ms): one compute pass after the
// step orders the alive list as the renderer's sortMode asks, then writes an instance per live
// particle, first drawn first, and the stream's indirect draw record, so the CPU never learns the
// count. Unsorted particles keep the alive list's order.

export { GpuStream, Instance } from "./gpuDraw/shared";
export { KeyBindings, KeyParams, simKeysCs } from "./gpuDraw/keys";
export {
	MergeBindings, SortBindings, SortInput, SortParams, simMergeCs, simSortBlocksCs,
} from "./gpuDraw/sort";
export { DrawView, GpuOrder, destroy, none, orderGpu } from "./gpuDraw/order";
export { PointBindings, PointParams, simPointsCs, writePointsGpu } from "./gpuDraw/points";
export { VisualBindings, simVisualsCs, writeVisualsGpu } from "./gpuDraw/visuals";
export {
	MeshBindings, MeshParams, MeshStream, simMeshesCs, writeMeshesGpu,
} from "./gpuDraw/meshes";
