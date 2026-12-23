import { BlendMode } from "../../gpu/state";
import { EffectInstance } from "../../particles/effect";
import { TrailChains } from "../../particles/trail";
import { NodeRef, TileCell } from "../node";
import { Tile, Vec2, Color } from "../types";

export struct ParticleEmitter2D {
	effect: EffectInstance;
	// The TileGroup the particles draw into; its frame is the effect's simulation space.
	node: NodeRef;
	// Per system: its sheet frames, each centred on the particle.
	frames: Vec<Vec<Tile>>;
	cells: TileCell[];
	blends: Vec<BlendMode>;
	// Neighbouring systems of one blend draw into one TileGroup: run r holds the systems before
	// runEnds[r]. Run 0 is `node` and the later ones its children, so they share its frame.
	runNodes: Vec<NodeRef>;
	runEnds: Vec<int32>;
	// Holds the trail nodes, then the particles' node: attach it to draw the effect.
	root: NodeRef;
	// Per system with trails: its Graphics node and the tile its trails sample.
	trailSystems: Vec<int32>;
	trailNodes: Vec<NodeRef>;
	trailTiles: Vec<Tile>;
	chains: TrailChains;
	points: Vec2[];
	uvs: Vec2[];
	colors: Color[];
}
