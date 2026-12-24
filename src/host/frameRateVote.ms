// The refresh rate to ask the display for: what the last two seconds' frames could hold, never
// above the fastest mode. Swappy's vote (SwappyCommon.h:155-168, SwappyCommon.cpp:506-536, 821-838
// @044fd03). A game draws every frame and Swappy counts on it; a screen that stood still asks for
// the fastest again, so what moves next starts there.

const SAMPLED_MS: float64 = 2000.0;
const LONGEST_FRAME_MS: float64 = 100.0;
const FRAME_MARGIN_MS: float64 = 1.0;
const VOTE_MARGIN_HZ: float64 = 1.0;
const STILL_MS: float64 = 500.0;

struct FrameSample {
	atMs: float64;
	cpuMs: float64;
	gpuMs: float64;
}

export class FrameRateVote {
	fastest: float64;
	rate: float64;
	samples: FrameSample[] = [];

	constructor(fastest: float64) {
		this.fastest = fastest;
		this.rate = fastest;
	}

	// The new rate to ask for, or null while the one asked for stands.
	add(atMs: float64, cpuMs: float64, gpuMs: float64): float64 | null {
		const drawn: int32 = this.samples.length as int32;
		if (drawn > 0 && atMs - this.samples[drawn - 1].atMs > STILL_MS) {
			this.samples = [];
			return this.asked(this.fastest);
		}
		this.samples.push({
			atMs: atMs,
			cpuMs: Math.min(cpuMs, LONGEST_FRAME_MS),
			gpuMs: Math.min(gpuMs, LONGEST_FRAME_MS),
		});
		while (this.samples.length >= 2 && atMs - this.samples[1].atMs > SAMPLED_MS) { this.samples.shift(); }
		if (atMs - this.samples[0].atMs <= SAMPLED_MS) { return null; }
		return this.asked(Math.min(1000.0 / this.frameMs(), this.fastest));
	}

	private asked(wanted: float64): float64 | null {
		if (Math.abs(wanted - this.rate) <= VOTE_MARGIN_HZ) { return null; }
		this.rate = wanted;
		return wanted;
	}

	private frameMs(): float64 {
		let cpu: float64 = 0.0;
		let gpu: float64 = 0.0;
		for (const s of this.samples) {
			cpu += s.cpuMs;
			gpu += s.gpuMs;
		}
		return Math.max(cpu, gpu) / (this.samples.length as float64) + FRAME_MARGIN_MS;
	}
}
