import {
	Vec4f,
	clamp,
	discard,
	dot,
	length,
	max,
	min,
	mix,
	normalize,
	reflect,
	saturate,
	textureSample,
	vec2f,
	vec3f,
	vec4f,
} from "../../shader/std";
import {
	LitBindings,
	LitKey,
	cookieSpotSample,
	dirShadowAt,
	faceOf,
	lightWindow,
	linearToSrgb,
	litClusterOf,
	litLightOf,
	litShapeOf,
	litTexelOf,
	recordCookieAt,
	occlusionAt,
	recordShadowAt,
	shapedSample,
	shapedSpecularDir,
	splitSum,
	srgbToLinear,
	toneMapped,
	fogged,
	writtenAlpha,
} from "../shader3d";
import { PhysicalFragmentInput } from "./vertex";
import { MapTexels, mapAt, uvAt } from "./maps";
import { TangentFrame, frameOf, bentNormal, PhysicalSlopes, slopesOf } from "./frames";
import { schlick, filmFresnel, f0OfSchlick } from "./fresnel";
import { squared, brightest } from "./scalars";
import { PhysicalSurface } from "./surface";
import { physicalDirect } from "./direct";
import { physicalIndirect } from "./indirect";
import { beersLaw, transmittedLight } from "./transmission";

export function physicalFs(input: PhysicalFragmentInput, b: LitBindings, key: LitKey): Vec4f {
	return physicalColor(input, b, key, slopesOf(input, b));
}

export function physicalColor(
	input: PhysicalFragmentInput, b: LitBindings, key: LitKey, slopes: PhysicalSlopes,
): Vec4f {
	const params = b.physicalParams.physSurface;
	const roles0 = b.physicalParams.roles0;
	const roles1 = b.physicalParams.roles1;
	const roles2 = b.physicalParams.roles2;
	const roles3 = b.physicalParams.roles3;
	const roles4 = b.physicalParams.roles4;
	const uvs = input.surfaceUvs;
	const glass = b.physicalParams.physGlass;
	// The maps by number, whatever role a stock key gives the slot. With transmission, map 7 is the
	// scene's copy and no role reads it.
	const texels: MapTexels = {
		texel1: textureSample(b.baseTexture, b.baseSampler, uvAt(b, uvs, 1.0)),
		texel2: textureSample(b.metalRoughTexture, b.mapSampler2, uvAt(b, uvs, 2.0)),
		texel3: textureSample(b.occlusionTexture, b.mapSampler3, uvAt(b, uvs, 3.0)),
		texel4: textureSample(b.emissiveTexture, b.mapSampler4, uvAt(b, uvs, 4.0)),
		texel5: textureSample(b.normalTexture, b.mapSampler5, uvAt(b, uvs, 5.0)),
		texel6: textureSample(b.mapTexture6, b.mapSampler6, uvAt(b, uvs, 6.0)),
		texel7: textureSample(b.specularTexture, b.mapSampler7, uvAt(b, uvs, 7.0)),
	};

	const baseTexel = mapAt(texels, roles0.x);
	const base = b.physicalParams.physBase;
	const alpha = base.a * input.vertexColor.a * baseTexel.a;
	if (key.cutout) {
		if (alpha < params.w) {
			discard();
		}
	}
	const albedo = base.rgb * srgbToLinear(input.vertexColor.rgb) * srgbToLinear(baseTexel.rgb);

	const flags = b.physicalParams.physGrain.w;
	const face = faceOf(flags, input.frontFacing);
	const outward = normalize(input.worldNormal);
	const surfaceNormal = outward * face;
	const derived: TangentFrame = { along: slopes.along, across: slopes.across };
	const tangents = frameOf(derived, outward, input.worldTangent, face);
	let n = surfaceNormal;
	if (roles0.z > 0.5) {
		n = bentNormal(tangents, surfaceNormal, mapAt(texels, roles0.z).rgb,
			b.physicalParams.physEmissive.w);
	}
	let coatNormal = surfaceNormal;
	if (roles1.w > 0.5) {
		const coatDerived: TangentFrame = { along: slopes.coatAlong, across: slopes.coatAcross };
		const coatTangents = frameOf(coatDerived, outward, input.worldTangent, face);
		coatNormal = bentNormal(coatTangents, surfaceNormal, mapAt(texels, roles1.w).rgb,
			b.physicalParams.physCoat.z);
	}

	// lights_physical_fragment.glsl.js.
	const curved = slopes.curved;
	const metalRough = mapAt(texels, roles0.y);
	const metalness = params.x * metalRough.b;
	const roughness = min(max(params.y * metalRough.g, 0.045) + curved, 1.0);
	const occlusion = min(1.0 + params.z * (mapAt(texels, roles0.w).r - 1.0),
		occlusionAt(b, input.fragCoord.xy));
	const coatParams = b.physicalParams.physCoat;
	const ior = coatParams.w;
	const specularParams = b.physicalParams.physSpecular;
	const strength = specularParams.w * mapAt(texels, roles2.z).a;
	const tint = specularParams.rgb * srgbToLinear(mapAt(texels, roles2.w).rgb);
	const dielectric = min(squared((ior - 1.0) / (ior + 1.0)) * tint, vec3f(1.0)) * strength;
	const blended = mix(dielectric, albedo, metalness);
	const eye = normalize(b.frameParams.cameraPosition.xyz - input.worldPosition);
	const nv = saturate(dot(n, eye));
	const response = splitSum(roughness, nv);

	const filmParams = b.physicalParams.physFilm;
	const filmThickness = roles3.w > 0.5
		? mix(filmParams.z, filmParams.w, mapAt(texels, roles3.w).g) : filmParams.w;
	let film = filmThickness > 0.0 ? saturate(filmParams.x * mapAt(texels, roles3.z).r) : 0.0;
	let filmDielectric = vec3f(0.0);
	let filmMetal = vec3f(0.0);
	if (film > 0.0) {
		filmDielectric = filmFresnel(filmParams.y, nv, filmThickness, dielectric);
		filmMetal = filmFresnel(filmParams.y, nv, filmThickness, albedo);
	}

	const grain = b.physicalParams.physGrain;
	let lean = grain.xy;
	if (roles4.x > 0.5) {
		const polar = mapAt(texels, roles4.x).rgb;
		const turned = polar.xy * 2.0 - 1.0;
		const direction = turned / max(length(turned), 1.0e-6);
		lean = vec2f(grain.x * direction.x - grain.y * direction.y,
			grain.y * direction.x + grain.x * direction.y) * polar.z;
	}
	const anisotropy = saturate(length(lean));
	const heading = anisotropy > 0.0 ? lean / max(length(lean), 1.0e-6) : vec2f(1.0, 0.0);

	const thickness = glass.y * mapAt(texels, roles3.y).g;
	const through = grain.z * mapAt(texels, roles4.y).a;
	const throughColor = b.physicalParams.physThrough.rgb *
		srgbToLinear(mapAt(texels, roles4.z).rgb) *
		beersLaw(thickness * brightest(input.physScale), b.physicalParams.physAttenuation.rgb,
			glass.w);
	const transmission = glass.x * mapAt(texels, roles3.x).r;
	const surface: PhysicalSurface = {
		normal: n,
		eye: eye,
		albedo: albedo,
		diffuse: albedo * (1.0 - metalness),
		metalness: metalness,
		roughness: roughness,
		dielectric: dielectric,
		blended: blended,
		f90: mix(strength, 1.0, metalness),
		compensation: vec3f(1.0) + blended * (1.0 / max(response.x + response.y, 1.0e-4) - 1.0),
		coatNormal: coatNormal,
		coat: saturate(coatParams.x * mapAt(texels, roles1.y).r),
		coatRoughness: min(max(coatParams.y * mapAt(texels, roles1.z).g, 0.045) + curved, 1.0),
		sheenColor: b.physicalParams.physSheen.rgb * srgbToLinear(mapAt(texels, roles2.x).rgb),
		sheenRoughness: clamp(b.physicalParams.physSheen.w, 0.0001, 1.0) *
			mapAt(texels, roles2.y).a,
		film: film,
		filmF: mix(filmDielectric, filmMetal, metalness),
		filmDielectricF0: f0OfSchlick(filmDielectric, 1.0, nv),
		filmMetalF0: f0OfSchlick(filmMetal, 1.0, nv),
		alphaT: mix(roughness * roughness, 1.0, anisotropy * anisotropy),
		along: tangents.along * heading.x + tangents.across * heading.y,
		across: tangents.across * heading.x - tangents.along * heading.y,
		anisotropy: anisotropy,
		retro: saturate(b.physicalParams.physAttenuation.w * mapAt(texels, roles4.w).r),
		through: through,
		throughColor: throughColor * (1.0 - metalness),
		transmission: transmission,
	};

	const position = input.worldPosition;
	const indirect = physicalIndirect(surface, b, occlusion);
	let under = indirect.under;
	let coat = indirect.coat;
	const dir = b.lightParams.dirLight;
	// A light behind a surface that lets it through is shadowed from the far side's offset.
	let shadow: float32 = 1.0;
	if (key.shadowed) {
		const side: float32 = through > 0.0 && dot(surfaceNormal, dir.xyz) < 0.0 ? -1.0 : 1.0;
		shadow = dirShadowAt(position, surfaceNormal * side, b, key);
	}
	if (dir.w > 0.0) {
		const sun = physicalDirect(surface, dir.xyz, dir.xyz,
			srgbToLinear(b.lightParams.dirColor.rgb) * (dir.w * shadow));
		under = under + sun.under;
		coat = coat + sun.coat;
	}
	for (let k = 0; k < (b.lightParams.dirCount.x as int32); k++) {
		const fill = b.lightParams.fillLights[k];
		const lit = physicalDirect(surface, fill.xyz, fill.xyz,
			srgbToLinear(b.lightParams.fillColors[k].rgb) * fill.w);
		under = under + lit.under;
		coat = coat + lit.coat;
	}
	const mirrored = reflect(-eye, n);
	const cluster = litClusterOf(input.fragCoord.xy, position, b);
	for (let k = 0; k < cluster.y + cluster.z; k++) {
		const i = litLightOf(b, cluster, k);
		const at = litTexelOf(b, i, 0);
		const tint = litTexelOf(b, i, 1);
		const shape = litShapeOf(b, key, i);
		const cookie = recordCookieAt(position, b, key, i);
		let toward = at.xyz - position;
		let highlight = toward;
		let reach = lightWindow(length(toward), tint.a);
		if (cookie.w > 0.5) {
			const sample = cookieSpotSample(position, at, tint);
			toward = sample.xyz;
			highlight = sample.xyz;
			reach = sample.w;
		} else if (shape.w > 0.5) {
			const second = litTexelOf(b, i, 3);
			const third = litTexelOf(b, i, 4);
			const sample = shapedSample(position, at, tint, shape, second, third,
				litTexelOf(b, i, 5));
			toward = sample.xyz;
			highlight = shapedSpecularDir(position, mirrored, sample.xyz, at, shape, second, third);
			reach = sample.w;
		}
		if (reach > 0.0) {
			const side: float32 = through > 0.0 && dot(surfaceNormal, toward) < 0.0 ? -1.0 : 1.0;
			const lit = physicalDirect(surface, toward, highlight,
				srgbToLinear(tint.rgb) * cookie.rgb *
					(reach * at.w * recordShadowAt(position, surfaceNormal * side, b, key, i)));
			under = under + lit.under;
			coat = coat + lit.coat;
		}
	}

	if (transmission > 0.0) {
		under = under + transmittedLight(surface, input, b, thickness) * transmission;
	}
	under = under + b.physicalParams.physEmissive.rgb * srgbToLinear(mapAt(texels, roles1.x).rgb);
	const coatFresnel = schlick(vec3f(0.04), 1.0, saturate(dot(coatNormal, eye)));
	const light = under * (vec3f(1.0) - surface.coat * coatFresnel) + coat * surface.coat;
	const rgb = fogged(linearToSrgb(light), position, flags, b, key);
	return vec4f(toneMapped(rgb, b.frameParams.frame), writtenAlpha(flags, alpha));
}

// A cutout caster: alpha as physicalFs cuts it. gltfPhysicalRead.ms gives the base map slot 1.
export function physicalShadowFs(input: PhysicalFragmentInput, b: LitBindings, key: LitKey): void {
	if (key.cutout) {
		let texel = vec4f(1.0);
		if (b.physicalParams.roles0.x > 0.5) {
			texel = textureSample(b.baseTexture, b.baseSampler, uvAt(b, input.surfaceUvs, 1.0));
		}
		if (b.physicalParams.physBase.a * input.vertexColor.a * texel.a <
			b.physicalParams.physSurface.w) {
			discard();
		}
	}
}
