// A ParticleEffect played as one thing: its systems step together on one clock, and each step
// hands the parent's events to its sub-emitters before the children step, so a child is born in
// the step its parent's particle died, collided or was born (tests/unity/goldens/subemitter_*).

export { EffectErrorKind, EffectError, EffectInstance } from "./effect/instance";
export { gpuEffectGap } from "./effect/target";
export { create } from "./effect/create";
export { playEffect, stopEffect, closeEffect, isAlive, updateEffect } from "./effect/play";
export { triggerSubEmitter } from "./effect/events";
