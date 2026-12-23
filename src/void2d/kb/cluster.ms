import { KbShapeConfig } from "./config";
import { kbIndicBeginCluster, kbIndicEndCluster } from "./indic";
import { KbScratch } from "./scratch";
import { KB_SHAPER_INDIC, KB_SHAPER_KHMER, KB_SHAPER_MYANMAR, KB_SHAPER_USE } from "./shapeTables";
import { useBeginCluster, useEndCluster } from "./cluster/universal";
import { khmerBeginCluster } from "./cluster/khmer";
import { myanmarBeginCluster, myanmarEndCluster } from "./cluster/myanmar";

// The C leaves Result at Glyph->Next for the shapers with no clusters.
export function kbBeginCluster(
	s: KbScratch,
	m: Span<uint8>,
	config: KbShapeConfig,
	glyph: int32,
): int32 {
	s.realCluster = false;

	return match (config.shaper) {
		KB_SHAPER_INDIC => kbIndicBeginCluster(s, m, config, glyph),
		KB_SHAPER_USE => useBeginCluster(s, glyph),
		KB_SHAPER_KHMER => khmerBeginCluster(s, config, glyph),
		KB_SHAPER_MYANMAR => myanmarBeginCluster(s, glyph),
		_ => s.storage.glyphs[glyph].next,
	};
}

export function kbEndCluster(s: KbScratch, config: KbShapeConfig): void {
	match (config.shaper) {
		KB_SHAPER_INDIC => {
			kbIndicEndCluster(s, config);
		},
		KB_SHAPER_USE => {
			useEndCluster(s, config);
		},
		KB_SHAPER_MYANMAR => {
			myanmarEndCluster(s);
		},
		_ => {
		},
	};
}
