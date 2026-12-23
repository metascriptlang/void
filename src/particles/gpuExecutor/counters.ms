// The counters buffer: the dead stack's height, the alive list's length, how many slots from the
// first have ever held a particle, and the dead height Init may pop down to this step.
export const COUNT_DEAD: int32 = 0;
export const COUNT_ALIVE: int32 = 1;
export const COUNT_REACH: int32 = 2;
export const COUNT_DEAD_SNAPSHOT: int32 = 3;
// The events the step recorded, and the children its parents' events ask it to bear.
export const COUNT_EVENTS: int32 = 4;
export const COUNT_BIRTHS: int32 = 5;
// The particles born so far of a system whose parents' events bear them.
export const COUNT_BORN: int32 = 6;
export const COUNTERS: int32 = 7;

// What a step records for sub-emitters, one bit a kind, and an event's kind: a Birth event is one
// particle's step, EVENT_BORN when it was born in it.
export const WANTS_BIRTH: int32 = 1;
export const WANTS_COLLISION: int32 = 2;
export const WANTS_DEATH: int32 = 4;
export const EVENT_BIRTH: float32 = 0.0;
export const EVENT_BORN: float32 = 1.0;
export const EVENT_COLLISION: float32 = 2.0;
export const EVENT_DEATH: float32 = 3.0;
// A child to bear: (place, age), colour, (size factor, lifetime factor), (rotation, its index among
// the event's children), (the parent's velocity, how many those are); its seed is a word of its
// own.
export const BIRTH_ROWS: int32 = 5;
