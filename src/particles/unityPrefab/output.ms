import { vec3 } from "../../math/math3d";
import {
	CustomDataMode, CustomDataModule, CustomDataStream, LightsModule, ParticleSortMode,
	RenderAlignment, RendererModule, RenderMode, TrailMode, TrailModule, TrailTextureMode,
} from "../asset";
import { ParticleColor, WHITE } from "../curve";
import { PrefabError, PrefabErrorKind } from "./error";
import { Place } from "./place";
import { curve, gradient } from "./curves";
import { documentOf, placeOf } from "./hierarchy";

const LIGHT: int32 = 108;

// A Light component's colour for the Lights module, or white when the module names none.
function lightColor(m: Place): Result<ParticleColor, PrefabError> {
	const id: string = try m.reference("light");
	if (id == "0") { return Result.ok(WHITE); }
	const light: int32 | null = m.file.documentOf(id);
	if (light == null || m.file.documents[light].classId != LIGHT) {
		return Result.err(m.errorAt("light", PrefabErrorKind.BadReference, id));
	}
	return m.file.placeOf(light, m.path).color("m_Color");
}

export function readLights(m: Place, ref lights: LightsModule): Result<void, PrefabError> {
	lights.enabled = try m.flag("enabled");
	lights.ratio = try m.number("ratio");
	lights.useRandomDistribution = try m.flag("randomDistribution");
	lights.useParticleColor = try m.flag("color");
	lights.sizeAffectsRange = try m.flag("range");
	lights.alphaAffectsIntensity = try m.flag("intensity");
	lights.range = try m.curve("rangeCurve");
	lights.intensity = try m.curve("intensityCurve");
	lights.maxLights = try m.integer("maxLights");
	lights.color = try lightColor(m);
	return Result.ok(null);
}

export function readTrails(m: Place, ref trails: TrailModule): Result<void, PrefabError> {
	trails.enabled = try m.flag("enabled");
	trails.mode = (try m.oneOf("mode", 2)) as TrailMode;
	trails.ratio = try m.number("ratio");
	trails.lifetime = try m.curve("lifetime");
	trails.minVertexDistance = try m.number("minVertexDistance");
	trails.textureMode = (try m.oneOf("textureMode", 5)) as TrailTextureMode;
	const scale: Place = try m.field("textureScale");
	trails.textureScale = vec3(try scale.number("x"), try scale.number("y"), 0.0);
	trails.worldSpace = try m.flag("worldSpace");
	trails.dieWithParticles = try m.flag("dieWithParticles");
	trails.sizeAffectsWidth = try m.flag("sizeAffectsWidth");
	trails.sizeAffectsLifetime = try m.flag("sizeAffectsLifetime");
	trails.inheritParticleColor = try m.flag("inheritParticleColor");
	trails.colorOverLifetime = try m.gradient("colorOverLifetime");
	trails.widthOverTrail = try m.curve("widthOverTrail");
	trails.colorOverTrail = try m.gradient("colorOverTrail");
	trails.ribbonCount = try m.integer("ribbonCount");
	trails.splitSubEmitterRibbons = try m.flag("splitSubEmitterRibbons");
	trails.attachRibbonsToTransform = try m.flag("attachRibbonsToTransform");
	return Result.ok(null);
}

function customStream(m: Place, i: int32): Result<CustomDataStream, PrefabError> {
	return Result.ok({
		mode: (try m.oneOf(`mode${i}`, 3)) as CustomDataMode,
		vectorComponentCount: try m.integer(`vectorComponentCount${i}`),
		x: try m.curve(`vector${i}_0`),
		y: try m.curve(`vector${i}_1`),
		z: try m.curve(`vector${i}_2`),
		w: try m.curve(`vector${i}_3`),
		color: try m.gradient(`color${i}`),
	});
}

export function readCustomData(m: Place, ref data: CustomDataModule): Result<void, PrefabError> {
	data.enabled = try m.flag("enabled");
	data.first = try customStream(m, 0);
	data.second = try customStream(m, 1);
	return Result.ok(null);
}

export function readRenderer(m: Place, ref renderer: RendererModule): Result<void, PrefabError> {
	const enabled: boolean = try m.flag("m_Enabled");
	const mode: RenderMode = (try m.oneOf("m_RenderMode", 6)) as RenderMode;
	renderer.renderMode = enabled ? mode : RenderMode.None;
	renderer.alignment = (try m.oneOf("m_RenderAlignment", 5)) as RenderAlignment;
	renderer.sortMode = (try m.oneOf("m_SortMode", 7)) as ParticleSortMode;
	renderer.sortingFudge = try m.number("m_SortingFudge");
	renderer.sortingOrder = try m.integer("m_SortingOrder");
	renderer.minParticleSize = try m.number("m_MinParticleSize");
	renderer.maxParticleSize = try m.number("m_MaxParticleSize");
	renderer.lengthScale = try m.number("m_LengthScale");
	renderer.velocityScale = try m.number("m_VelocityScale");
	renderer.cameraVelocityScale = try m.number("m_CameraVelocityScale");
	renderer.normalDirection = try m.number("m_NormalDirection");
	renderer.pivot = try m.vector("m_Pivot");
	renderer.flip = try m.vector("m_Flip");
	renderer.allowRoll = try m.flag("m_AllowRoll");
	renderer.freeformStretching = try m.flag("m_FreeformStretching");
	renderer.rotateWithStretchDirection = try m.flag("m_RotateWithStretchDirection");
	return Result.ok(null);
}
