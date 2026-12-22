// A Raiser guest, such as a game in the Alloium editor, plays a ParticleSystem: on the CPU, since a
// guest has no device. Run: msc run --target=raiser tests/raiser/particleSystem.ms
import { ParticleSystemAsset, SimTarget } from "../../src/particles/asset";
import { constantCurve } from "../../src/particles/curve";
import { ParticleSystem, playSystem, updateSystem } from "../../src/particles/system";
import { identity } from "../../src/math/math3d";

let asset = ParticleSystemAsset.defaults();
asset.main.maxParticles = 512;
asset.emission.rateOverTime = constantCurve(60.0);
const made = ParticleSystem.create(asset, 7);
asset.simTarget = SimTarget.Gpu;
const forced = ParticleSystem.create(asset, 7);
if (made.ok) {
	let sys = made.value;
	playSystem(sys, identity());
	for (let i = 0; i < 30; i++) { const stepped = updateSystem(sys, 1.0 / 60.0, identity()); }
	const played = sys.simTarget == SimTarget.Cpu && sys.count >= 29 && sys.count <= 30;
	console.log(played && !forced.ok ? "ok" : `target ${sys.simTarget} alive ${sys.count} forced ${forced.ok}`);
}
