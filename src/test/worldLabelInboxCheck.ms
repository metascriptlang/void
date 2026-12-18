// A label made with a caller's font never loads the default font, and a label that never faced
// the camera resizes its quad when its text grows. Both make a label on a device: the dummy
// device under -d:voidDummy.

when (voidDummy) {
	import { Vec3 } from "../math/math3d";
	import { doorSetup, doorSubmitFrame } from "../gpu/doorGpu.ms";
	import { FontId, FontError, addFont, defaultFaceLoads } from "../void2d/font";
	import { MOVING_UNLIT_MATERIAL_UNIFORM_LENGTH } from "../void3d/gpu3d";
	import { DrawContext, closeContext } from "../void3d/draw";
	import { Scene3D } from "../void3d/scene";
	import {
		WorldLabel, WorldLabelStyle, WorldLabelError, closeLabel, refreshLabel, setLabelText,
	} from "../void3d/worldLabel";
	import { textStyle } from "../void2d/node";
	import { setup2d, frameEnd } from "../void2d/draw";
	import { Scene2D } from "../void2d/node";
	import { add, paint, close } from "../void2d/scene";
	import { glyphAtlas } from "../void2d/labelText";
	import { dispose } from "../void2d/glyphAtlas";
	import { rgba } from "../void2d/types";
	import { approx } from "./helpers";
}

const RGBA8 = 2;
const NO_DEPTH = 0;
const PIXELS_PER_UNIT: float32 = 10.0;

let deviceOpen: boolean = false;

when (voidDummy) {
	function openDevice(): void {
		if (deviceOpen) { return; }
		doorSetup(null, null, RGBA8, NO_DEPTH, 1);
		setup2d();
		deviceOpen = true;
	}

	function labelFont(): FontId {
		const added: Result<FontId, FontError> = addFont("assets/font.ttf");
		if (!added.ok) { unreachable; }
		return added.value;
	}

	function labelIn(scene: Scene3D, text: string, font: FontId): WorldLabel {
		const style: WorldLabelStyle = { ...WorldLabelStyle.plainStyle(PIXELS_PER_UNIT), font: font };
		const made: Result<WorldLabel, WorldLabelError> =
			WorldLabel.create(scene, scene.rootId(), text, style);
		if (!made.ok) { unreachable; }
		return made.value;
	}

	function quadScaleOf(label: WorldLabel): Vec3 {
		return label.scene.locals[label.scene.liveRow(label.node, "test")].scale;
	}

	function fitsText(label: WorldLabel): boolean {
		const scale: Vec3 = quadScaleOf(label);
		return approx(scale.x, (label.width as float32) / PIXELS_PER_UNIT) &&
			approx(scale.y, (label.height as float32) / PIXELS_PER_UNIT);
	}

	test "a label made in a caller's font shapes in it and never loads the default font" {
		openDevice();
		const context: DrawContext = DrawContext.withUniformCapacity(MOVING_UNLIT_MATERIAL_UNIFORM_LENGTH);
		const scene: Scene3D = Scene3D.create(context);
		const font: FontId = labelFont();
		const loadsBefore: int32 = defaultFaceLoads();
		const label: WorldLabel = labelIn(scene, "Hello", font);
		assert refreshLabel(label);
		assert label.text.textStyle().font == font;
		assert label.width > 0;
		assert defaultFaceLoads() == loadsBefore;
		closeLabel(label);
		closeContext(context);
	}

	test "a label that never faced the camera widens its quad when its text grows" {
		openDevice();
		const context: DrawContext = DrawContext.withUniformCapacity(MOVING_UNLIT_MATERIAL_UNIFORM_LENGTH);
		const scene: Scene3D = Scene3D.create(context);
		const label: WorldLabel = labelIn(scene, "Hi", labelFont());
		assert refreshLabel(label);
		const before: float32 = quadScaleOf(label).x;
		assert fitsText(label);
		setLabelText(label, "Hello from Neon");
		assert refreshLabel(label);
		assert quadScaleOf(label).x > before;
		assert fitsText(label);
		closeLabel(label);
		closeContext(context);
	}

	test "a label the atlas refused stays stale and draws its glyph once the page frees" {
		openDevice();
		glyphAtlas.dispose();
		const pageSize: int32 = glyphAtlas.pageSize;
		const maxPages: int32 = glyphAtlas.maxPages;
		glyphAtlas.pageSize = 32;
		glyphAtlas.maxPages = 1;
		const holderScene = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
		const holder = holderScene.label("M", 38.0, rgba(1.0, 1.0, 1.0, 1.0));
		holderScene.add(holder);
		holderScene.paint(800.0, 400.0, 1.0);
		frameEnd();
		holderScene.clearChanges();
		const context: DrawContext = DrawContext.withUniformCapacity(MOVING_UNLIT_MATERIAL_UNIFORM_LENGTH);
		const scene: Scene3D = Scene3D.create(context);
		const style: WorldLabelStyle = { ...WorldLabelStyle.plainStyle(PIXELS_PER_UNIT), font: labelFont(), fontSize: 38.0 };
		const made: Result<WorldLabel, WorldLabelError> = WorldLabel.create(scene, scene.rootId(), "H", style);
		if (!made.ok) { unreachable; }
		const label: WorldLabel = made.value;
		assert refreshLabel(label);
		frameEnd();
		assert label.stale;
		assert refreshLabel(label);
		frameEnd();
		assert label.stale;
		holder.dispose();
		holderScene.paint(800.0, 400.0, 1.0);
		frameEnd();
		assert refreshLabel(label);
		assert !label.stale;
		assert !refreshLabel(label);
		closeLabel(label);
		closeContext(context);
		holderScene.close();
		glyphAtlas.dispose();
		glyphAtlas.pageSize = pageSize;
		glyphAtlas.maxPages = maxPages;
	}

	test "glyphs new to a label redrawn after another in one frame go on a page no earlier replay read" {
		openDevice();
		const context: DrawContext = DrawContext.withUniformCapacity(3 * MOVING_UNLIT_MATERIAL_UNIFORM_LENGTH);
		const scene: Scene3D = Scene3D.create(context);
		doorSubmitFrame();
		frameEnd();
		const first: WorldLabel = labelIn(scene, "Jo", labelFont());
		assert refreshLabel(first);
		const pages: int32 = glyphAtlas.pages.length as int32;
		const second: WorldLabel = labelIn(scene, "Kv", labelFont());
		assert refreshLabel(second);
		assert !second.stale;
		assert (glyphAtlas.pages.length as int32) == pages + 1;
		doorSubmitFrame();
		frameEnd();
		const third: WorldLabel = labelIn(scene, "Yq", labelFont());
		assert refreshLabel(third);
		assert !third.stale;
		assert (glyphAtlas.pages.length as int32) == pages + 1;
		closeLabel(first);
		closeLabel(second);
		closeLabel(third);
		closeContext(context);
	}
}
