// The GPU target on WebGL2, which has neither compute nor storage: vertex stages whose outputs are
// captured (transform feedback), as Godot's GLES3 renderer steps its particles
// (particles_storage.cpp:791-797 @e7cfa29; ledger webgl2-gpu-path.md). A slot is a point of eight
// vec4. Spawn n takes slot n % capacity, so no free list is kept and seeds are T0's.

export { SLOT_FLOATS, SLOT_VARYINGS, SlotInput } from "./gpuFeedback/slot";
export {
	BornInput, NoFragment, SlotOutput, bornStage, slotBornVs, slotStepVs, stepStage, undrawnFs,
} from "./gpuFeedback/step";
export {
	NoPointFragment, NoVisualFragment, POINT_VARYINGS, PointOutput, VISUAL_VARYINGS, VisualOutput,
	VisualSlotBindings, pointStage, slotPointVs, slotVisualVs, undrawnPointFs, undrawnVisualFs,
	visualStage,
} from "./gpuFeedback/instances";
