import { readFile } from "std/fs";
import { JsonValue } from "std/serialize/json/types";

// The rows a recorded oracle holds under `key`; `check` names the reader in a refusal.
export function oracleRows(check: string, path: string, key: string): JsonValue {
	const text = readFile(path);
	if (!text.ok) {
		console.log(`${check}: ${path} cannot be read`);
		unreachable;
	}
	const parsed = JSON.parseValue(text.value);
	if (!parsed.ok) {
		console.log(`${check}: ${path} is not JSON`);
		unreachable;
	}
	return parsed.value.getDynamicField(key);
}
