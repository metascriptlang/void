// What scripts/asset.test.mjs ships: a file of its own, one of a library, and one only dead code names.
import { asset } from "../../../../src/loader/asset";
import { libraryNote } from "../../assetLib/note";

export function neverCalled(): string { return asset("../art/unused.txt"); }

console.log(asset("../art/card.png"));
console.log(libraryNote());
