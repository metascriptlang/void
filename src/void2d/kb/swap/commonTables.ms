import { KB_SIZE_CLASS_DEFINITION_2, KB_SIZE_COVERAGE, kbU16, kbUn16, kbSwapU16At } from "../blob";
import { KbSwapContext, kbSwapArray16Context, kbAlreadyVisited } from "./context";

export function kbSwapCoverage(
	m: Span<uint8>,
	c: KbSwapContext,
	coverage: int64,
): void {
	if (!kbAlreadyVisited(c, coverage)) {
		kbSwapArray16Context(m, c, coverage, 2);

		const u16Count: int64 = match (m.kbU16(coverage)) {
			1 => m.kbUn16(coverage + 2),2 => m.kbUn16(coverage + 2) * 3,_ => 0,
		};
		kbSwapArray16Context(m, c, coverage + KB_SIZE_COVERAGE, u16Count);
	}
}

export function swapDevice(m: Span<uint8>, c: KbSwapContext, device: int64): void {
	if (!kbAlreadyVisited(c, device)) {
		kbSwapArray16Context(m, c, device, 3);
	}
}

export function kbSwapClassDefinition(
	m: Span<uint8>,
	c: KbSwapContext,
	base: int64,
): void {
	if (!kbAlreadyVisited(c, base)) {
		m.kbSwapU16At(base);

		match (m.kbU16(base)) {
			1 => {
				kbSwapArray16Context(m, c, base + 2, 2);
				kbSwapArray16Context(m, c, base + 6, m.kbUn16(base + 4));
			},
			2 => {
				m.kbSwapU16At(base + 2);
				kbSwapArray16Context(
					m,
					c,
					base + KB_SIZE_CLASS_DEFINITION_2,
					m.kbUn16(base + 2) * 3,
				);
			},
			_ => {
			},
		};
	}
}

export function swapCoverages(
	m: Span<uint8>,
	c: KbSwapContext,
	base: int64,
	coverageOffsets: int64,
	count: int32,
): void {
	for (let coverageIndex: int64 = 0; coverageIndex <
	(count as int64); coverageIndex++) {
		kbSwapCoverage(m, c, base + m.kbUn16(coverageOffsets + coverageIndex * 2));
	}
}
