// A Raiser guest (neon's guest bridge, .inbox/void ParticleEffect note) encodes and decodes a
// ParticleEffect with std's typed JSON. Run: msc run --target=raiser tests/raiser/particleEffectJson.ms
import { ParticleEffect, ParticleSystemAsset, defaults } from "../../src/particles/asset";

const effect: ParticleEffect = { systems: [ParticleSystemAsset.defaults(), ParticleSystemAsset.defaults()] };
const text = JSON.stringify(effect);
const back = JSON.parse<ParticleEffect>(text);
if (!back.ok) {
	console.log(`refused: ${back.error}`);
} else {
	console.log(JSON.stringify(back.value) == text ? "ok" : "differs");
}
