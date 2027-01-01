import { registerStockGroup } from "../../void3d/stockRows";
import { gfxSetup } from "../../host/gpu";
import { MATERIAL_UNIFORM_SLOT } from "../../void3d/gpu3d";
import { rootId } from "../../void3d/scene";
import { CampfireError, bailedAt, tree } from "./stage";
import { toonBlock, litValues, litMaterial, groundMaterial } from "./materials";
import { bakedStoneFrames, addLogGroup, placePieces } from "./pieces";
import {
	makeBillboards,
	reserveBillboardBlocks,
	addBillboardMaterials,
	placeBillboards,
	flameFrameMeshes,
} from "./billboards";
import { addLights } from "./lights";
import { setupParticles } from "./particles";
import { setupAnimations } from "./animations";
import { applySettings } from "./look";

let campfireReady: boolean = false;

function setupDraws(): Result<void, CampfireError> {
	try makeBillboards();
	const litBlock = try toonBlock(MATERIAL_UNIFORM_SLOT, litValues(0.0));
	try reserveBillboardBlocks();
	const lit = try litMaterial(litBlock);
	const ground = try groundMaterial(lit);
	try addBillboardMaterials();
	const root = tree.rootId();
	addLogGroup(root);
	addLights(root);
	try placePieces(root, lit, ground);
	try placeBillboards(root);
	const particles = setupParticles(root);
	if (!particles.ok) {
		return Result.err(bailedAt(`the particles, ${particles.error.toString()}`));
	}
	const animated = setupAnimations(flameFrameMeshes(), bakedStoneFrames());
	if (!animated.ok) {
		return Result.err(bailedAt(`the animations, ${animated.error.toString()}`));
	}
	return Result.ok(null);
}

export function initCampfire(): void {
	// Until a macro can answer Material.keyed (compiler card 2027-01-02), the rows are named here.
	registerStockGroup("*", "*", "CUTOUT:SHADOWED:SHADOW_PCF5");
	gfxSetup();
	campfireReady = setupDraws().ok;
	applySettings();
}

export function sceneIsReady(): boolean { return campfireReady; }
