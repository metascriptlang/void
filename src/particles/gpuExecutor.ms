// The GPU target of the block executor (ledger ~/metascript/.wt/traces/void-particles/
// gpu-executor.md). State stays on the GPU and nothing is read back: T0's column buffer, Unity's
// dead stack popped by Init up to a snapshot of its count (VFXInit.template:117-121,186-189
// @09e812d) and pushed by Update, which takes its thread as the slot, skips one that holds no
// particle and appends the living to the draw's list (VFXUpdate.template:67-123). In slot order the
// columns are read as they lie: through a list the last step had shuffled, one integration of 1M
// cost 1.98 ms on m1m against 0.42 (vfx-graph-speed.md R13). Unity walks the capacity; here it ends
// at the highest slot ever held, so a system pays for the most it has had alive. A step is four
// dispatches in one compute pass: init, args (how far the update walks), update, finish (snapshot
// the dead count and set the draw's instance count to the alive list's length, so the draw reads
// the count where the GPU wrote it, as Unity's output does).

export {
	BIRTH_ROWS, COUNTERS, COUNT_ALIVE, COUNT_BIRTHS, COUNT_BORN, COUNT_DEAD, COUNT_DEAD_SNAPSHOT,
	COUNT_EVENTS, COUNT_REACH, EVENT_BIRTH, EVENT_BORN, EVENT_COLLISION, EVENT_DEATH, WANTS_BIRTH,
	WANTS_COLLISION, WANTS_DEATH,
} from "./gpuExecutor/counters";
export { INSIDE, SimInput, cell } from "./gpuExecutor/cells";
export {
	ALIVE_ARGS_OFFSET, ArgsBindings, BIRTH_ARGS_OFFSET, EVENT_ARGS_OFFSET, FinishBindings,
	SORT_ARGS_OFFSET, SORT_BLOCK, simArgsCs, simBirthArgsCs, simFinishCs,
} from "./gpuExecutor/dispatchArgs";
export { bear, shapeAsked, simBirthCs, simInitCs, spawns } from "./gpuExecutor/init";
export { Struck, kept, simUpdateCs, vacant, vacate } from "./gpuExecutor/update";
export {
	GpuSimState, aliveArgs, aliveList, birthSeedsBuffer, birthsBuffer, columnsBuffer,
	countersBuffer, create, deadBuffer, destroy, eventsBuffer, seedsBuffer,
} from "./gpuExecutor/state";
export { GpuStepPlan, endPart, firstPart, planStep } from "./gpuExecutor/plan";
export { GpuUpdate, SIM_WORKGROUP, recordPart, stepGpu } from "./gpuExecutor/record";
