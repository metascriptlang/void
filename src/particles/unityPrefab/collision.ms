import {
	CollisionMode, CollisionModule, CollisionType, TriggerAction, TriggerModule,
} from "../asset";
import { PrefabError, PrefabErrorKind } from "./error";
import { Place } from "./place";
import { curve } from "./curves";
import { documentOf, isTransform, planeOf } from "./hierarchy";

export function readCollision(m: Place, ref collision: CollisionModule): Result<void, PrefabError> {
	collision.enabled = try m.flag("enabled");
	collision.collisionType = (try m.oneOf("type", 2)) as CollisionType;
	collision.mode = (try m.oneOf("collisionMode", 2)) as CollisionMode;
	collision.dampen = try m.curve("m_Dampen");
	collision.bounce = try m.curve("m_Bounce");
	collision.lifetimeLoss = try m.curve("m_EnergyLossOnCollision");
	collision.minKillSpeed = try m.number("minKillSpeed");
	collision.maxKillSpeed = try m.number("maxKillSpeed");
	collision.radiusScale = try m.number("radiusScale");
	collision.sendCollisionMessages = try m.flag("collisionMessages");
	collision.collidesWith = try m.layerMask("collidesWith");
	collision.planes = [];
	for (const item of try m.items("m_Planes")) {
		const id: string = try item.text("fileID");
		if (id == "0") { continue; }
		const transform: int32 | null = m.file.documentOf(id);
		if (transform == null || !m.file.documents[transform].isTransform()) {
			return Result.err({ kind: PrefabErrorKind.BadReference, path: item.path, detail: id });
		}
		collision.planes.push(try planeOf(m.file, transform, item.path));
	}
	return Result.ok(null);
}

export function readTrigger(m: Place, ref trigger: TriggerModule): Result<void, PrefabError> {
	trigger.enabled = try m.flag("enabled");
	trigger.inside = (try m.oneOf("inside", 3)) as TriggerAction;
	trigger.outside = (try m.oneOf("outside", 3)) as TriggerAction;
	trigger.enter = (try m.oneOf("enter", 3)) as TriggerAction;
	trigger.exit = (try m.oneOf("exit", 3)) as TriggerAction;
	trigger.radiusScale = try m.number("radiusScale");
	for (const item of try m.items("primitives")) {
		if ((try item.text("fileID")) != "0") {
			return Result.err({
				kind: PrefabErrorKind.Unsupported,
				path: item.path,
				detail: "trigger colliders are scene references",
			});
		}
	}
	return Result.ok(null);
}
