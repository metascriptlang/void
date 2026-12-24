// Heaps' forward specular (h3d/shader/DirLight.hx, PointLight.hx with enableSpecular, BaseMesh.hx
// specColor and specPower) on the lit programs of both presets, run on the CPU against the formula
// written out here: the light adds colour * specColor * pow(max(dot(reflect(-l, n), v), 0), power)
// to the diffuse, and AmbientLight.hx multiplies the sum by the surface colour.

import { glslIr, glslLinkedIr } from "../shader/emit";
import { BlockMember } from "../shader/blockMember";
import { ResourceKind } from "../shader/ir";
import { blockMembers } from "../shader/layout";
import { linkedProgram } from "../shader/link";
import {
	Mat4x4f, Texture2d, Vec3f, Vec4f, mat4x4f, max, normalize, pow, reflect, vec3f, vec4f,
} from "../shader/std";
import { vec3 } from "../math/math3d";
import {
	FORWARD_SPECULAR_COLOR,
	FORWARD_SPECULAR_LENGTH,
	FORWARD_SPECULAR_POWER,
	MATERIAL_UNIFORM_LENGTH,
	MATERIAL_UNIFORM_SLOT,
	Preset,
	Program,
	ProgramKey,
	castIn,
	declares,
	forwardSpecularBase,
	uniformBlockLength,
	withForwardSpecular,
} from "../void3d/gpu3d";
import { appendForwardSpecular } from "../void3d/material";
import { programEffects } from "../void3d/programEffects";
import {
	LitBindings, LitKey, linearToSrgb, litFs, litVs, srgbToLinear,
} from "../void3d/shader3d";
import { pixelArtLitFs } from "../void3d/pixelArt3d";
import { oneCascade, oneLayer } from "./shadowHelpers";
import { LightRecord, SceneLights, pointRecord, sceneLights } from "./lightHelpers";

function identity(): Mat4x4f {
	return mat4x4f(
		vec4f(1.0, 0.0, 0.0, 0.0), vec4f(0.0, 1.0, 0.0, 0.0),
		vec4f(0.0, 0.0, 1.0, 0.0), vec4f(0.0, 0.0, 0.0, 1.0),
	);
}

function none(): Vec4f {
	return vec4f(0.0, 0.0, 0.0, 0.0);
}

function white(): Texture2d {
	return { width: 1, height: 1, texels: [1.0, 1.0, 1.0, 1.0] };
}

const POSITION: Vec3f = vec3f(0.5, 0.5, 0.5);
const NORMAL: Vec3f = vec3f(0.0, 1.0, 0.0);
const BASE: Vec4f = vec4f(0.9, 0.5, 0.25, 1.0);
const AMBIENT: Vec4f = vec4f(0.25, 0.3, 0.4, 0.0);
const SUN_COLOR: Vec4f = vec4f(1.0, 0.9, 0.8, 0.0);
// Toward the light, 45 degrees off the normal; the mirror view is along (1, 1, 0).
const TOWARD: Vec3f = normalize(vec3f(-1.0, 1.0, 0.0));
const SPECULAR: Vec4f = vec4f(0.5, 0.4, 0.3, 8.0);

function bindings(sun: float32, camera: Vec3f, records: Vec<LightRecord>): LitBindings {
	const lights: SceneLights = sceneLights(AMBIENT, vec4f(TOWARD.x, TOWARD.y, TOWARD.z, sun),
		SUN_COLOR, records);
	return {
		materialParams: {
			material: vec4f(0.0, 0.0, 0.0, 0.0), materialColor: vec4f(1.0, 1.0, 1.0, 1.0),
		},
		forwardSpecularMaterialParams: {
			material: vec4f(0.0, 0.0, 0.0, 0.0), materialColor: vec4f(1.0, 1.0, 1.0, 1.0),
			specular: SPECULAR,
		},
		lightParams: lights.lightParams,
		lightRecords: lights.lightRecords,
		clusterRecords: lights.clusterRecords,
		clusterIndices: lights.clusterIndices,
		frameParams: {
			frame: vec4f(0.0, 1.0, 0.0, 0.0),
			cameraPosition: vec4f(camera.x, camera.y, camera.z, 0.0),
		},
		shadowParams: oneCascade(identity(), none(), identity(), none(), 1.0),
		shadowMap: oneLayer(white()),
		spotShadowMap: oneLayer(white()),
		cubeShadowMap: oneLayer(white()),
		shadowDepthMap: { width: 0, height: 0, layers: 0, texels: [] },
		cookieTexture: { width: 0, height: 0, texels: [] },
		ambientOcclusion: { width: 0, height: 0, texels: [] },
		baseTexture: white(),
		baseSampler: { nearest: true },
		backTexture: white(),
		dissolveTexture: white(),
		dissolveSampler: { nearest: true },
		emissiveTexture: white(),
		normalTexture: white(),
		metalRoughTexture: white(),
		occlusionTexture: white(),
		envDiffuse: { size: 0, texels: [] }, envSpecular: { size: 0, texels: [] },
		reflectionTexture: { size: 0, texels: [] },
		specularTexture: white(),
		mapTexture6: { width: 0, height: 0, texels: [] },
		reflectionSampler: { nearest: true },
	};
}

function coreShaded(key: LitKey, b: LitBindings): Vec3f {
	return litFs({
		worldPosition: POSITION, worldNormal: NORMAL, baseColor: BASE, frontFacing: true,
		fragCoord: vec4f(0.5, 0.5, 0.5, 1.0),
	}, b, key).color.rgb;
}

function toonShaded(key: LitKey, b: LitBindings): Vec3f {
	return pixelArtLitFs({
		worldPosition: POSITION, worldNormal: NORMAL, baseColor: BASE, depth01: 0.5,
		frontFacing: true, fragCoord: vec4f(0.5, 0.5, 0.5, 1.0),
	}, b, key).color.rgb;
}

// Heaps' term for one light toward `toward`, seen from `camera`.
function heapsSpecular(toward: Vec3f, camera: Vec3f): Vec3f {
	const r = normalize(reflect(-toward, NORMAL));
	const view = normalize(camera - POSITION);
	return SPECULAR.rgb * pow(max(dot3(r, view), 0.0), SPECULAR.w);
}

function dot3(a: Vec3f, b: Vec3f): float32 {
	return a.x * b.x + a.y * b.y + a.z * b.z;
}

function lit(light: Vec3f): Vec3f {
	return linearToSrgb(srgbToLinear(BASE.rgb) * light);
}

function near(a: Vec3f, b: Vec3f): boolean {
	const tolerance: float32 = 0.0001;
	return Math.abs(a.x - b.x) < tolerance && Math.abs(a.y - b.y) < tolerance &&
		Math.abs(a.z - b.z) < tolerance;
}

function sunLight(sun: float32, camera: Vec3f, specular: boolean): Vec3f {
	const diffuse = max(dot3(NORMAL, TOWARD), 0.0) * sun;
	let shine = vec3f(0.0, 0.0, 0.0);
	if (specular) { shine = heapsSpecular(TOWARD, camera) * sun; }
	return srgbToLinear(AMBIENT.rgb) + srgbToLinear(SUN_COLOR.rgb) * (vec3f(diffuse) + shine);
}

const MIRROR: Vec3f = vec3f(0.5 + 2.0, 0.5 + 2.0, 0.5);
const ASKEW: Vec3f = vec3f(0.5 + 1.0, 0.5 + 2.0, 0.5 + 0.5);

test "a directional light adds Heaps' specular to its diffuse before the surface multiplies both" {
	for (const camera of [MIRROR, ASKEW]) {
		const b = bindings(1.0, camera, []);
		assert near(coreShaded({ forwardSpecular: true }, b), lit(sunLight(1.0, camera, true)));
		assert near(coreShaded({}, b), lit(sunLight(1.0, camera, false)));
		assert near(toonShaded({ forwardSpecular: true }, b), lit(sunLight(1.0, camera, true)));
	}
	const b = bindings(1.0, MIRROR, []);
	assert !near(coreShaded({ forwardSpecular: true }, b), coreShaded({}, b));
}

test "a point light's specular takes its colour, power and the window its diffuse takes" {
	const at = vec4f(0.5, 1.5, 0.5, 0.75);
	const tint = vec4f(0.6, 0.8, 1.0, 4.0);
	const records: Vec<LightRecord> = [pointRecord(at, tint)];
	const camera = vec3f(0.5, 2.5, 0.5);
	const b = bindings(0.0, camera, records);
	const toLight = at.xyz - POSITION;
	const distance = Math.sqrt(dot3(toLight, toLight)) as float32;
	const window = (1.0 - distance / tint.w) * (1.0 - distance / tint.w);
	const diffuse = srgbToLinear(tint.rgb) * (window * max(dot3(NORMAL, normalize(toLight)), 0.0) * at.w);
	const shine = srgbToLinear(tint.rgb) * heapsSpecular(normalize(toLight), camera) * (window * at.w);
	const ambient = srgbToLinear(AMBIENT.rgb);
	assert near(coreShaded({ forwardSpecular: true }, b), lit(ambient + diffuse + shine));
	assert near(coreShaded({}, b), lit(ambient + diffuse));
	assert near(toonShaded({ forwardSpecular: true }, b), lit(ambient + diffuse + shine));
}

const LIT_VS = glslIr(litVs);
const LIT_FS = glslLinkedIr(litFs, litVs);

function members(features: string[], block: string): BlockMember[] {
	const m = linkedProgram(LIT_VS, LIT_FS, features, programEffects("CORE", "litFs", features));
	if (!m.ok) { throw new Error("internal: litFs does not link: " + m.error); }
	for (let i = 0; i < m.value.resources.length; i++) {
		const r = m.value.resources[i];
		if (r.kind != ResourceKind.UniformBlock || r.name != block) { continue; }
		const found = blockMembers(m.value, i);
		if (!found.ok) { throw new Error("internal: " + block + ": " + found.error); }
		return found.value;
	}
	throw new Error("internal: litFs has no uniform block " + block);
}

test "a forward-specular key's block is the plain block and then the specular vec4" {
	const key: ProgramKey = ProgramKey.of(Program.Lit).withForwardSpecular();
	assert forwardSpecularBase(key) == MATERIAL_UNIFORM_LENGTH;
	assert uniformBlockLength(key, MATERIAL_UNIFORM_SLOT) ==
		MATERIAL_UNIFORM_LENGTH + FORWARD_SPECULAR_LENGTH;
	const block = members(["FORWARD_SPECULAR"], "forwardSpecularMaterialParams");
	let offset: int32 = -1;
	for (const member of block) {
		if (member.name == "specular") { offset = member.offset; }
	}
	assert offset == forwardSpecularBase(key) + FORWARD_SPECULAR_COLOR;
	let values: Vec<float32> = [0.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];
	appendForwardSpecular(values, key, vec3(1.0, 0.5, 0.25), 2.0, 50.0);
	assert values.length == uniformBlockLength(key, MATERIAL_UNIFORM_SLOT);
	assert values[MATERIAL_UNIFORM_LENGTH + FORWARD_SPECULAR_COLOR] == 2.0 &&
		values[MATERIAL_UNIFORM_LENGTH + FORWARD_SPECULAR_COLOR + 1] == 1.0 &&
		values[MATERIAL_UNIFORM_LENGTH + FORWARD_SPECULAR_COLOR + 2] == 0.5 &&
		values[MATERIAL_UNIFORM_LENGTH + FORWARD_SPECULAR_POWER] == 50.0;
}

test "forward specular is declared on the lit programs of both presets, skinned and shadowed, and casts plain" {
	for (const program of [Program.Lit, Program.LitTextured]) {
		for (const preset of [Preset.Core, Preset.PixelArt]) {
			for (const shadowed of [false, true]) {
				for (const skinned of [false, true]) {
					const plain: ProgramKey = {
						...ProgramKey.of(program).withPreset(preset), shadowed: shadowed,
						skinned: skinned,
					};
					const key: ProgramKey = plain.withForwardSpecular();
					assert declares(key), key.describe();
				}
			}
		}
	}
	const cast = castIn(ProgramKey.of(Program.LitTextured).withForwardSpecular());
	assert cast.ok && !cast.value.forwardSpecular;
}
