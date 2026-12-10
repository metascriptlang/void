import { FilterMode, Wrap } from "../gpu/state";
import { MaterialKind } from "./materialKind";
import { Program } from "./program";

// Whether the shadow pass draws the material (h3d.mat.Material.castShadows), and Only for a
// caster the colour passes leave out (Godot's and Unity's shadows-only casting mode).
export enum ShadowCasting {
	Off,
	On,
	Only,
}

// The faces the shadow pass culls for a material. Main is Heaps' rule, `refreshProps` copying the
// main pass's culling into the "shadow" pass (h3d/mat/Material.hx:283); the others are the
// shadow pass's own culling that Heaps leaves to the caller (`getPass("shadow").culling`) and
// three.js names `Material.shadowSide` (WebGLShadowMap.js:486-490) by the side it draws, so
// CullBack is shadowSide FrontSide, CullFront is BackSide, None is DoubleSide.
export enum ShadowCulling {
	Main,
	None,
	CullBack,
	CullFront,
}

// What a Raiser guest, which cannot reach the GPU, says about a material it wants: a built-in
// program and its kind, the texture by path, and the values of the program's material block
// (its MATERIAL_UNIFORM_SLOT, or BILLBOARD_UNIFORM_SLOT for a billboard or particle). The host
// realises it with describedMaterial.ms addDescribedMaterial.
export struct MaterialDescription {
	program: Program;
	kind: MaterialKind;
	texture: string | null;
	filter: FilterMode;
	wrap: Wrap;
	uniforms: Vec<float32>;
	castShadows: ShadowCasting;
	receiveShadows: boolean;
	staticShadows: boolean;
	shadowCulling: ShadowCulling;
}

export function castsShadowsByDefault(program: Program): boolean {
	return program == Program.Lit || program == Program.LitTextured ||
		program == Program.UnlitTextured;
}

export function receivesShadowsByDefault(program: Program): boolean {
	return program == Program.Lit || program == Program.LitTextured;
}

// Material.ofKind's defaults, and the texture defaults of Neon's useTexture.
export function of(this typeof MaterialDescription, program: Program, kind: MaterialKind): MaterialDescription {
	return {
		program: program,
		kind: kind,
		texture: null,
		filter: FilterMode.Linear,
		wrap: Wrap.Clamp,
		uniforms: [],
		castShadows: castsShadowsByDefault(program) ? ShadowCasting.On : ShadowCasting.Off,
		receiveShadows: receivesShadowsByDefault(program),
		staticShadows: false,
		shadowCulling: ShadowCulling.Main,
	};
}

// Whether `next` keeps `held`'s material and only rewrites its block's values in place.
export function onlyUniformsDiffer(held: MaterialDescription, next: MaterialDescription): boolean {
	return held.program == next.program && held.kind == next.kind && held.texture == next.texture &&
		held.filter == next.filter && held.wrap == next.wrap &&
		held.uniforms.length == next.uniforms.length && held.castShadows == next.castShadows &&
		held.receiveShadows == next.receiveShadows && held.staticShadows == next.staticShadows &&
		held.shadowCulling == next.shadowCulling;
}
