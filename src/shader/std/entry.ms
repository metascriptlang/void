export function builtin(): void {}
export function location(): void {}
export function binding(): void {}
export function sampleType(): void {}
export function samplerType(): void {}
export function feature(): void {}
export function interpolate(): void {}
export function access(): void {}
export function format(): void {}

export function discard(): never {
	unreachable("discard: a fragment is discarded only on the GPU");
}

export function hook<P>(phase: P): P { return phase; }
