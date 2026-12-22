// Programs that must stop: each `// expect <case>: <message>` line of a file names an argument and
// what the program says as it stops; `// expect: <message>` runs it with none. A `// flags:` line
// adds defines. A run that ends well, or stops saying something else, fails.
import {
	BuildNode,
	LazyPath,
	addPrefixedOutputDirectoryArg,
	executable,
	systemCommand,
} from "std/build";
import { basename } from "std/fs/path";

const STOPS =
	"program=$1 source=$2 ran=0 failed=0; while IFS= read -r line || [ -n \"$line\" ]; do line=${line%$'\\r'}; " +
	'case $line in "// expect"*) ;; *) continue ;; esac; ' +
	'pattern="^// expect ?([A-Za-z0-9_.]*): (.+)$"; ' +
	'[[ $line =~ $pattern ]] || { echo "unreadable: $line"; failed=1; continue; }; ' +
	"name=${BASH_REMATCH[1]} says=${BASH_REMATCH[2]} ran=$((ran + 1)); " +
	'out=$("$program" ${name:+"$name"} 2>&1 < /dev/null); code=$?; ' +
	'if [ $code -eq 0 ] || ! grep -qF -- "$says" <<< "$out"; then failed=1; ' +
	'echo "$name did not stop with: $says (exit $code)"; tail -3 <<< "$out"; fi; ' +
	'done < "$source"; echo "$ran runs"; [ $ran -gt 0 ] && [ $failed -eq 0 ]';

// reads <accepts|refuses> <the source's lines>
const FAKE_STOPS =
	'judge=$1 fake=$2/fake; mkdir -p "$2"; bad=0; ' +
	'printf \'#!/bin/bash\\n[ "$1" = other ] && echo "a wrong size" || echo "draw: no pass"; [ "$1" = well ]\\n\' > "$fake"; ' +
	'chmod +x "$fake"; ' +
	'reads() { got=refuses; printf "$2" > "$fake.ms"; ! bash -c "$judge" stops "$fake" "$fake.ms" > /dev/null || got=accepts; ' +
	'[ $got = "$1" ] || { bad=1; echo "the judge $got $2"; }; }; ' +
	"reads accepts '// expect: draw: no pass\\n'; " +
	"reads accepts '// expect late: draw: no pass\\r\\n// expect again: no pass'; " +
	"reads refuses '// expect well: draw: no pass\\n'; " +
	"reads refuses '// expect other: draw: no pass\\n'; " +
	"reads refuses '// expect late: draw: no pass\\n// expect other: draw: no pass\\n'; " +
	"reads refuses '// expect late: draw: no pass\\n// expect late draw\\n'; " +
	"reads refuses 'draw();\\n'; " +
	"exit $bad";

export function stopsAnswers(): BuildNode {
	const command = systemCommand(["bash", "-c", FAKE_STOPS, "judge", STOPS], {
		expectExitCode: 0,
		description: "the judge refuses a run that ends well, other words and an unreadable line",
	});
	const _dir = command.addPrefixedOutputDirectoryArg("", "judge");
	return command;
}

export function stops(
	source: LazyPath,
	text: string,
	inputs: LazyPath[],
	needs: BuildNode[],
): BuildNode {
	const defines: string[] = [];
	for (const line of text.split("\n")) {
		if (line.startsWith("// flags: ")) {
			for (const flag of line.slice("// flags: ".length).trim().split(" ")) {
				if (!flag.startsWith("-d:")) {
					throw new Error(`${source.sub}: a flag other than -d: ${flag}`);
				}
				defines.push(flag.slice("-d:".length));
			}
		}
	}
	const program = executable({ entry: source, defines });
	const command = systemCommand(["bash", "-c", STOPS, "stops", program, source], {
		env: { VOID_QUIET_WINDOW: "1" },
		inputs,
		expectExitCode: 0,
		description: `${basename(source.sub)} stops and says why`,
	});
	for (const node of needs) {
		command.deps.push(node);
	}
	return command;
}
