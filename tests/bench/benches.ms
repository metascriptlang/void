// The benches that need no define, in one build: the argument names the one to run, and only that one's
// module body runs (tests/bench/check.ms passes it, tools/build/budgets.ms builds it).
import { argv, exit } from "std/process";

async function run(name: string): Promise<void> {
	match (name) {
		"EditorBlink" => await import("./benchEditorBlink"),
		"Editor" => await import("./benchEditor"),
		"EditorTyping" => await import("./benchEditorTyping"),
		"Scroll" => await import("./benchScroll"),
		"Sprites" => await import("./benchSprites"),
		"Text" => await import("./benchText"),
		"Ui" => await import("./benchUi"),
		_ => {
			console.log(`FAIL benches: none is named '${name}'`);
			exit(1);
		},
	};
}

run(argv.length > 1 ? argv[1] : "");
