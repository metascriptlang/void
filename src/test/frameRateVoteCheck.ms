import { FrameRateVote } from "../host/frameRateVote";

function votesOf(vote: FrameRateVote, fromMs: float64, seconds: float64, everyMs: float64, cpuMs: float64, gpuMs: float64): float64[] {
	const out: float64[] = [];
	for (let at: float64 = fromMs; at < fromMs + seconds * 1000.0; at += everyMs) {
		const asked = vote.add(at, cpuMs, gpuMs);
		if (asked !== null) { out.push(asked); }
	}
	return out;
}

function near(a: float64, b: float64): boolean { return Math.abs(a - b) < 0.01; }

test "frames that hold the fastest rate leave it asked for" {
	assert votesOf(new FrameRateVote(120.0), 0.0, 10.0, 8.33, 3.0, 5.0).length == 0;
}

test "nothing is asked before two seconds of frames" {
	assert votesOf(new FrameRateVote(120.0), 0.0, 2.0, 10.0, 8.0, 10.1).length == 0;
}

test "the slower of the two processors, and a margin of one millisecond, make the rate" {
	const byGpu = votesOf(new FrameRateVote(120.0), 0.0, 4.0, 10.0, 7.7, 10.1);
	assert byGpu.length == 1 && near(byGpu[0], 1000.0 / 11.1);
	const byCpu = votesOf(new FrameRateVote(120.0), 0.0, 4.0, 20.0, 15.0, 10.1);
	assert byCpu.length == 1 && near(byCpu[0], 1000.0 / 16.0);
}

test "a rate that moves by less than one hertz is not asked again" {
	const vote = new FrameRateVote(120.0);
	assert votesOf(vote, 0.0, 4.0, 10.0, 5.0, 10.1).length == 1;
	assert votesOf(vote, 4000.0, 4.0, 10.0, 5.0, 10.15).length == 0;
}

test "the rate climbs back to the fastest once the frames allow it" {
	const vote = new FrameRateVote(120.0);
	votesOf(vote, 0.0, 4.0, 10.0, 5.0, 10.1);
	votesOf(vote, 4000.0, 4.0, 10.0, 3.0, 4.0);
	assert vote.rate == 120.0;
}

test "one stall weighs at most a hundred milliseconds" {
	const vote = new FrameRateVote(120.0);
	votesOf(vote, 0.0, 3.0, 8.0, 3.0, 5.0);
	assert vote.add(3000.0, 5000.0, 5.0) === null && vote.rate == 120.0;
}

test "a screen that stood still asks for the fastest again" {
	const vote = new FrameRateVote(120.0);
	assert votesOf(vote, 0.0, 4.0, 10.0, 5.0, 10.1).length == 1;
	assert vote.add(9000.0, 90.0, 90.0) === 120.0;
	assert votesOf(vote, 9010.0, 1.9, 10.0, 5.0, 10.1).length == 0;
}
