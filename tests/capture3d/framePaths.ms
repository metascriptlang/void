// Reaches every function tools/allocation3d.ms names; it is emitted as C and never run.
import "../../src/test/everyRow";
import "./captures";
import "../integration/cardTable";
import "../integration/dirShadow";
import "../integration/outlinePbr";
import "../integration/renderOrder";
import "../integration/screenDepth";
import "../integration/ssr";
import "../integration/worldLabel";
import { Mat4, Vec3 } from "../../src/math/math3d";
import { EffectInstance, updateEffect } from "../../src/particles/effect";
import { ParticleSystem } from "../../src/particles/system";
import { DrawContext } from "../../src/void3d/draw/context";
import { ParticleMeshes, writeParticleMeshes } from "../../src/void3d/particleMeshWriter";
import { ParticleWriter3D } from "../../src/void3d/particleWriter";
import { NodeId3D, Scene3D, detach } from "../../src/void3d/scene";

export function reaches(scene: Scene3D, id: NodeId3D): void {
	detach(scene, id);
}

export function writesMeshes(
	context: DrawContext, drawn: ParticleMeshes, ref writer: ParticleWriter3D, sys: ParticleSystem,
	eye: Vec3, forward: Vec3, up: Vec3,
): void {
	const runs = writeParticleMeshes(context, drawn, writer, sys, eye, forward, up);
	if (!runs.ok) { unreachable; }
}

export function plays(ref effect: EffectInstance, world: Mat4): void {
	if (!updateEffect(effect, 1.0 / 60.0, world).ok) { unreachable; }
}
