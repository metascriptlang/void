// The simulation blocks both targets run (docs/PARTICLES.md T2; ledger
// ~/metascript/.wt/traces/void-particles/gpu-executor.md): each is a function in the shader
// vocabulary over one particle, called between a load and a store of its columns, the shape of
// Unity VFX Graph's ${VFXProcessBlocks} (VFXCodeGenerator.cs:708 @09e812d). The CPU target calls
// them from cpuExecutor.ms, the GPU target from the kernels of gpuExecutor.ms.

export {
	DRAW_LIFETIME, DRAW_SPEED, DRAW_SIZE, DRAW_SIZE_Y, DRAW_SIZE_Z, DRAW_COLOR, DRAW_COLOR_LIFE,
	DRAW_SIZE_LIFE, DRAW_TURBULENCE, DRAW_FORCE, DRAW_VELOCITY, DRAW_LIMIT, DRAW_COLOR_SPEED,
	DRAW_SIZE_SPEED, DRAW_ROTATION, DRAW_ROTATION_Y, DRAW_ROTATION_Z, DRAW_FLIP, DRAW_GRAVITY,
	DRAW_INHERIT, DRAW_NOISE, DRAW_ROTATION_LIFE, DRAW_ROTATION_SPEED, DRAW_FRAME, DRAW_START_FRAME,
	DRAW_ROW, DRAW_LIFETIME_SPEED, DRAW_BIRTH, DRAW_SUB_EMITTER, DRAW_BURST_COUNT, DRAW_FLIP_U,
	DRAW_FLIP_V,
} from "./simBlocks/draws";
export {
	SimParams, SimStep, Column, Word, SIM_COUNT_LIMIT, simParams, simStride, simCapacity,
	simSpawnCount, spawnBase, spawnSeed,
} from "./simBlocks/step";
export {
	SimParticle, StartValues, inheriting, initParticle, spawnPlace, emitted, particleStep,
	ageParticle, isDead,
} from "./simBlocks/particle";
export {
	intoSimulation, outOfSimulation, orbitVelocity, dragBySize, dragged, limited, NoisePush,
	noisePush,
} from "./simBlocks/velocity";
export {
	within, rotationSign, turned, SheetRows, sheetTime, wrapped, sheetFrame,
} from "./simBlocks/looks";
export { MoveValues, forced, fallen, moveParticle, settled } from "./simBlocks/move";
