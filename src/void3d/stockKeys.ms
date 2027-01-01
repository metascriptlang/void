// The rows a program key is drawn with, named for registerStockSpec as PRESET/PROGRAM/FEATURES,
// computed at build from the keys the run computes (gltfProgramOf, casterKey).

import { error } from "std/meta";
import { Program, ProgramKey } from "./gpu3d";
import { casterKey } from "./gpu3d/drawnKeys";

@comptime function programName(program: Program): string {
	if (program == Program.Lit) { return "LIT"; }
	if (program == Program.LitTextured) { return "LIT_TEXTURED"; }
	if (program == Program.UnlitTextured) { return "UNLIT_TEXTURED"; }
	if (program == Program.Line) { return "LINE"; }
	error("stockEntries: a material's program is lit, textured, unlit or a line");
}

@comptime function featureNames(key: ProgramKey): string[] {
	const out: string[] = [];
	if (key.premultiplied) { out.push("PREMULTIPLIED"); }
	if (key.cutout) { out.push("CUTOUT"); }
	if (key.uvTransform) { out.push("UV_TRANSFORM"); }
	if (key.backTexture) { out.push("BACK_TEXTURE"); }
	if (key.dissolve) { out.push("DISSOLVE"); }
	if (key.emissive) { out.push("EMISSIVE"); }
	if (key.normalMap) { out.push("NORMAL_MAP"); }
	if (key.pbr) { out.push("PBR"); }
	if (key.pbrMaps) { out.push("PBR_MAPS"); }
	if (key.occlusionUvB) { out.push("OCCLUSION_UV_B"); }
	if (key.parallax) { out.push("PARALLAX"); }
	return out;
}

@comptime function entry(preset: string, program: string, features: string[]): string {
	return preset + "/" + program + "/" + features.join(":");
}

// `mesh` are the feature lists a mesh may add ("" for none); a receiver is also drawn shadowed
// while a frame has a shadow map, and `casts` adds its caster.
export @comptime function stockEntries(
	key: ProgramKey, receives: boolean, casts: boolean, mesh: string[],
): string[] {
	const out: string[] = [];
	const programs: string[] = [programName(key.program)];
	if (key.program == Program.Lit) { programs.push("LIT_RESIDENT"); }
	const own = featureNames(key);
	for (const added of mesh) {
		const more: string[] = added == "" ? [] : added.split(":");
		for (const program of programs) {
			out.push(entry("CORE", program, own.concat(more)));
			if (receives) {
				out.push(entry("CORE", program, own.concat(more).concat(["SHADOWED"])));
				const soft: string[] = ["SHADOWED", "SHADOW_PCF5"];
				out.push(entry("CORE", program, own.concat(more).concat(soft)));
			}
		}
		if (casts) {
			const cast = casterKey(key);
			out.push(entry("SHADOW", programName(cast.program), featureNames(cast).concat(more)));
		}
	}
	return out;
}
