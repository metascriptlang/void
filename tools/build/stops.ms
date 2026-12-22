// Programs that must stop: each `// expect <case>: <message>` line of a file names an argument and
// what the program says as it stops; `// expect: <message>` runs it with none. A `// flags:` line
// adds defines. A run that ends well, or stops saying something else, fails.
import { BuildNode, LazyPath, executable, systemCommand } from "std/build";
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
