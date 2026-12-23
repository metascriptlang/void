import { Node } from "std/meta";

// SimParams read out of the uniform block `b` binds. A macro and not a function, because a kernel
// calls every function it names and the programs' text would gain one.
export macro stepParams(b: Node): Node {
	return quote {
		({
			gravity: ${b}.params.gravity, turbulence: ${b}.params.turbulence,
			driftCell: ${b}.params.driftCell, driftFraction: ${b}.params.driftFraction,
			noiseCell: ${b}.params.noiseCell, noiseFraction: ${b}.params.noiseFraction,
			counts: ${b}.params.counts,
			words: ${b}.params.words,
			start: ${b}.params.start, looks: ${b}.params.looks,
			motion: ${b}.params.motion,
			speedLooks: ${b}.params.speedLooks, modules: ${b}.params.modules,
			origin: ${b}.params.origin, emitter: ${b}.params.emitter,
			acrossX: ${b}.params.acrossX, acrossY: ${b}.params.acrossY,
			acrossZ: ${b}.params.acrossZ,
			backX: ${b}.params.backX, backY: ${b}.params.backY, backZ: ${b}.params.backZ,
		})
	};
}
