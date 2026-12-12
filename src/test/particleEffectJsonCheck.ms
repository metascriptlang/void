import { readFile } from "std/fs";
import { ParticleEffect, SubEmitterProperty } from "../particles/asset";
import { importUnityPrefab } from "../particles/unityPrefab";

// A ParticleEffect crosses the Raiser guest bridge as std's typed JSON; these pin that every
// field of a Unity-shaped effect comes back, and that a broken stream is refused by its path.

const FIXTURES: string[] = ["fountain", "curves", "subEmitters", "trailsCollision"];

function loaded(name: string): ParticleEffect {
	const text = readFile(`tests/unity/prefabs/${name}.prefab`);
	if (!text.ok) { unreachable; }
	const made = importUnityPrefab(text.value);
	if (!made.ok) { unreachable; }
	return made.value;
}

function refusal(text: string): string {
	const back = JSON.parse<ParticleEffect>(text);
	if (back.ok) { unreachable; }
	return back.error;
}

test "each Unity fixture's effect reads back to the same JSON" {
	for (const name of FIXTURES) {
		const text = JSON.stringify(loaded(name));
		const back = JSON.parse<ParticleEffect>(text);
		if (!back.ok) { console.log(`${name}: ${back.error}`); }
		assert back.ok;
		assert JSON.stringify(back.value) == text;
	}
}

test "a sub-emitter's inherited properties survive the trip" {
	const effect = loaded("subEmitters");
	const back = JSON.parse<ParticleEffect>(JSON.stringify(effect));
	if (!back.ok) { unreachable; }
	const sent = effect.systems[0].subEmitters.subEmitters;
	const got = back.value.systems[0].subEmitters.subEmitters;
	assert got.length == sent.length;
	assert got[0].properties == (0 as BitSet<SubEmitterProperty>).incl(SubEmitterProperty.InheritColor);
	for (let i = 0; i < sent.length; i++) {
		assert got[i].properties == sent[i].properties && got[i].system == sent[i].system;
	}
}

test "a stream with a missing, mistyped or unknown member is refused by its path" {
	const text = JSON.stringify(loaded("subEmitters"));
	assert refusal(text.replace("\"emitProbability\":", "\"emitChance\":")).indexOf("emitProbability") >= 0;
	assert refusal(text.replace("\"maxParticles\":", "\"maxParticles\":\"many\",\"x\":")).indexOf("maxParticles") >= 0;
	assert refusal(text.replace("\"InheritColor\"", "\"InheritSmell\"")).indexOf("InheritSmell") >= 0;
}
