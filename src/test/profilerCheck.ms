import {
	NO_STAMP,
	NS_PER_MS,
	RING_CAPACITY,
	PACE_FRAMES,
	DurationRing,
	durationRing,
	ringPush,
	ringCount,
	ringPercentile,
	ringMax,
	ringAt,
	frameProfiler,
	invalidated,
	inputBegin,
	drawBegin,
	commit,
	present,
} from "../void2d/profiler";

function ms(n: int64): int64 { return n * NS_PER_MS; }

function hundredMilliseconds(): DurationRing {
	const r = durationRing(RING_CAPACITY);
	for (let i: int64 = 1; i <= 100; i++) { r.ringPush(ms(i)); }
	return r;
}

test "a percentile is the sorted sample at (n - 1) * numerator / 100" {
	const r = hundredMilliseconds();
	assert r.ringPercentile(0) == ms(1);
	assert r.ringPercentile(50) == ms(50);
	assert r.ringPercentile(90) == ms(90);
	assert r.ringPercentile(99) == ms(99);
	assert r.ringMax() == ms(100);
}

test "a percentile ignores the order the samples arrived in" {
	const r = durationRing(RING_CAPACITY);
	for (let i: int64 = 100; i >= 1; i--) { r.ringPush(ms(i)); }
	assert r.ringPercentile(90) == ms(90);
	assert r.ringMax() == ms(100);
	assert r.last == ms(1);
}

test "a ring holds its capacity and drops the oldest sample on the 1001st" {
	const r = durationRing(RING_CAPACITY);
	for (let i: int64 = 1; i <= 1000; i++) { r.ringPush(ms(i)); }
	assert r.ringCount() == 1000;
	assert r.ringPercentile(0) == ms(1);
	r.ringPush(ms(1001));
	assert r.ringCount() == 1000;
	assert r.ringPercentile(0) == ms(2);
	assert r.ringMax() == ms(1001);
	assert r.last == ms(1001);
	r.ringPush(ms(1002));
	assert r.ringPercentile(0) == ms(3);
}

test "a small ring wraps over its own oldest sample" {
	const r = durationRing(3);
	for (let i: int64 = 1; i <= 5; i++) { r.ringPush(ms(i)); }
	assert r.ringCount() == 3;
	assert r.ringPercentile(0) == ms(3);
	assert r.ringMax() == ms(5);
	assert r.ringAt(0) == ms(3) && r.ringAt(2) == ms(5);
}

test "a frame records draw, present and dirty-to-present from its stamps" {
	const p = frameProfiler();
	p.invalidated(ms(10));
	p.drawBegin(ms(20));
	p.commit(ms(25));
	const record = p.present(ms(26), ms(30));
	assert record.serial == 1;
	assert record.drawNs == ms(5);
	assert record.presentNs == ms(4);
	assert record.dirtyToPresentNs == ms(20);
	assert record.dirtyToPresentNs >= record.drawNs;
	assert record.invalidations == 1;
	assert p.draws.ringCount() == 1;
	assert p.dirtyToPresent.ringCount() == 1;
}

test "the first invalidation since the last draw is the dirty stamp" {
	const p = frameProfiler();
	p.invalidated(ms(10));
	p.invalidated(ms(12));
	p.invalidated(ms(14));
	p.drawBegin(ms(20));
	p.commit(ms(21));
	const record = p.present(ms(21), ms(22));
	assert record.dirtyToPresentNs == ms(12);
	assert record.invalidations == 3;
}

test "an invalidation during a draw is ignored and the next frame starts clean" {
	const p = frameProfiler();
	p.invalidated(ms(10));
	p.drawBegin(ms(20));
	p.invalidated(ms(21));
	p.commit(ms(22));
	p.present(ms(22), ms(23));
	p.drawBegin(ms(30));
	p.commit(ms(31));
	const record = p.present(ms(31), ms(32));
	assert record.dirtyToPresentNs == NO_STAMP;
	assert record.invalidations == 0;
}

test "a frame with no dirty stamp records draw only" {
	const p = frameProfiler();
	p.drawBegin(ms(5));
	p.commit(ms(7));
	const record = p.present(ms(7), ms(8));
	assert record.dirtyToPresentNs == NO_STAMP;
	assert record.inputLatencyNs == NO_STAMP;
	assert p.draws.ringCount() == 1;
	assert p.dirtyToPresent.ringCount() == 0;
	assert p.inputLatency.ringCount() == 0;
}

test "an invalidation after a commit belongs to the next frame" {
	const p = frameProfiler();
	p.drawBegin(ms(5));
	p.commit(ms(6));
	p.invalidated(ms(7));
	p.present(ms(8), ms(9));
	p.drawBegin(ms(10));
	p.commit(ms(11));
	const record = p.present(ms(11), ms(12));
	assert record.dirtyToPresentNs == ms(5);
}

test "three inputs in one frame are one latency sample and three events" {
	const p = frameProfiler();
	p.inputBegin(ms(10));
	p.inputBegin(ms(11));
	p.inputBegin(ms(12));
	p.invalidated(ms(10));
	p.drawBegin(ms(20));
	p.commit(ms(24));
	const record = p.present(ms(24), ms(26));
	assert record.inputEvents == 3;
	assert record.inputLatencyNs == ms(16);
	assert record.droppedInputs == 0;
	assert p.inputLatency.ringCount() == 1;
}

test "an input during a draw is counted as dropped and not sampled" {
	const p = frameProfiler();
	p.drawBegin(ms(20));
	p.inputBegin(ms(21));
	p.inputBegin(ms(22));
	p.commit(ms(24));
	const record = p.present(ms(24), ms(26));
	assert record.droppedInputs == 2;
	assert record.inputEvents == 0;
	assert record.inputLatencyNs == NO_STAMP;
	assert p.inputLatency.ringCount() == 0;
	p.drawBegin(ms(30));
	p.commit(ms(31));
	const next = p.present(ms(31), ms(32));
	assert next.droppedInputs == 0;
	assert next.inputEvents == 0;
	assert next.inputLatencyNs == NO_STAMP;
	assert p.inputLatency.ringCount() == 0;
}

test "the pace is present to present, whatever the draw took, and skips a still screen" {
	const p = frameProfiler();
	let at: int64 = 0;
	for (let i = 0; i < 400; i++) {
		at += ms(20 + (i % 10) as int64);
		if (i == 300) { at += ms(5000); }
		p.drawBegin(at - ms(4));
		p.commit(at - ms(2));
		p.present(at - ms(1), at);
	}
	assert p.paces.ringCount() == PACE_FRAMES && p.paceDraws.ringCount() == PACE_FRAMES;
	for (let i = 0; i < PACE_FRAMES; i++) {
		const pace: int64 = p.paces.ringAt(i);
		assert pace >= ms(20) && pace <= ms(29);
		assert p.paceDraws.ringAt(i) == ms(2);
	}
	assert p.paces.ringAt(PACE_FRAMES - 1) == ms(29);
	assert p.paces.ringAt(PACE_FRAMES - 2) == ms(28);
}
