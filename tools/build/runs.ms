// The runner of every program that opens a window and judges itself: it is built once and run once for
// each row, and a row says how the run must end and which lines it must print. A control row leaves
// the feature out and must be refused by the line that names what is missing, so a check that can no
// longer fail is itself a failure.
import {
	Arg,
	BuildNode,
	Command,
	Executable,
	LazyPath,
	LtoMode,
	Optimize,
	addArgs,
	addArtifactArg,
	addPrefixedOutputDirectoryArg,
	executable,
	path,
	systemCommand,
} from "std/build";
import { readFile } from "std/fs";
export interface Run {
	env?: string[];
	says: string[];
	// "0", "1", "!0" for any refusal, or "any".
	exit?: string;
	// Why a run that is no control must be refused.
	unbuilt?: string;
	never?: string;
	lines?: number;
	line?: string;
}

// An X server starts over when its last client leaves, and refuses the client that comes meanwhile.
export const XVFB_SCREEN = "-screen 0 1280x1024x24 -noreset";

// Where a run draws: into Xvfb's display on Linux, and after the session check on Windows. A build
// with `defines` of its own draws where they say.
export interface Screen {
	xvfb: string;
	needs: BuildNode[];
	defines?: string[];
}

// A CPU build into memory, which needs no display and no GPU and ends by itself.
export const MEMORY: Screen = { xvfb: "", needs: [], defines: ["voidCpu", "voidHeadless"] };

export interface Check {
	name: string;
	defines?: string[];
	release?: boolean;
	// Compiles on one system only, so tests/integration/programs.ms cannot import it.
	alone?: boolean;
	runs: Run[];
}

const JUDGE =
	'want=$1 count=$2 counted=$3 never=$4 program=$5 removed="the device was removed for"; shift 5; ' +
	'run=("$program"); ' +
	`[ -z "$VOID_XVFB" ] || run=("$VOID_XVFB" -a -s "${XVFB_SCREEN}" "$program"); ` +
	'out=$("${run[@]}" 2>&1); code=$?; ' +
	"out=${out//$'\\r'/}; printf '%s\\n' \"$out\"; " +
	'[[ "$*" == *"$removed"* ]] || ! grep -q "$removed" <<< "$out" || ' +
	'{ echo "the GPU was reset under this run, so it judges nothing: run it again"; exit 1; }; ' +
	'if [ "$want" = any ]; then :; elif [ "$want" = "!0" ]; then [ $code -ne 0 ]; else [ $code -eq "$want" ]; fi || ' +
	'{ echo "exit $code, expected $want"; exit 1; }; ' +
	'for line in "$@"; do grep -qE -- "$line" <<< "$out" || { echo "no line matches: $line"; exit 1; }; done; ' +
	'[ -z "$never" ] || ! grep -E -- "$never" <<< "$out" || { echo "it must not print: $never"; exit 1; }; ' +
	'[ "$count" = 0 ] || [ "$(grep -cE -- "$counted" <<< "$out")" = "$count" ] || ' +
	'{ echo "not $count lines match: $counted"; exit 1; }';

export function passes(line: string, envs: string[][] = [[]]): Run[] {
	return envs.map((env: string[]): Run => ({ env, says: [`^PASS ${line}`] }));
}

export function refused(says: string[], env: string[], exit: string = "!0"): Run {
	return { env, says, exit };
}

// A swapchain needs a display, and ssh on Windows runs in session 0, which has none.
const ON_THE_CONSOLE =
	"session=$(powershell -NoProfile -Command '(Get-Process -Id $PID).SessionId' | tr -d '\\r'); " +
	"case $session in [1-9]*) exit 0 ;; esac; " +
	'echo "a D3D12 run needs the console session, and this is session $session (ssh is 0). Build here, then from the ' +
	"same folder: desk.sh run --cwd <folder> -- bash -lc 'msc build readback' (~/metascript/.gate-host/README.md)\"; exit 1";

export function windowsConsole(): BuildNode {
	const check = systemCommand(["bash", "-c", ON_THE_CONSOLE], {
		expectExitCode: 0,
		description: "this session has a display to draw into",
	});
	check.hasSideEffects = true;
	return check;
}

function judgeCommand(
	run: Run,
	inputs: LazyPath[],
	screen: Screen,
	what: string,
	script: string,
): Command {
	const env: Record<string, Arg> = {
		VOID_QUIET_WINDOW: "1",
		VOID_XVFB: screen.xvfb,
		VOID_DUMMY_FRAMES: "100000",
	};
	for (const pair of run.env ?? []) {
		const at = pair.indexOf("=");
		env[pair.slice(0, at)] = pair.slice(at + 1);
	}
	const control = ["0", "any"].includes(run.exit ?? "0")
		? ""
		: `, ${run.unbuilt ?? "must be refused"}`;
	const command = systemCommand(["bash", "-c", script, "readback"], {
		env,
		inputs,
		expectExitCode: 0,
		description: [what, ...(run.env ?? [])].join(" ") + control,
	});
	for (const node of screen.needs) {
		command.deps.push(node);
	}
	return command;
}

function addExpectations(command: Command, program: Executable, run: Run): void {
	command.addArgs([run.exit ?? "0", String(run.lines ?? 0), run.line ?? "", run.never ?? ""]);
	command.addArtifactArg(program);
	command.addArgs(run.says);
}

const INTO_FRAMES = 'frames=$1; shift; mkdir -p "$frames"; export CAPTURE_PREFIX="$frames/frame"; ';

// The directory the run's captures land in.
export function captured(
	program: Executable,
	run: Run,
	inputs: LazyPath[],
	screen: Screen,
	what: string,
): LazyPath {
	const command = judgeCommand(run, inputs, screen, what, INTO_FRAMES + JUDGE);
	const frames = command.addPrefixedOutputDirectoryArg("", "frames");
	addExpectations(command, program, run);
	return frames;
}

const PROGRAMS = path("../../tests/integration/programs.ms");
const programsText = readFile(PROGRAMS.resolved());
const builtTogether = new Map<string, Executable>();

// One program holds them all, so its build is asked for once a screen and a mode.
function together(released: boolean, defines: string[]): Executable {
	const key = [String(released), ...defines].join(" ");
	const held = builtTogether.get(key);
	if (held != null) {
		return held;
	}
	const made = executable({
		entry: PROGRAMS,
		optimize: released ? Optimize.ReleaseSafe : Optimize.Debug,
		defines,
		// Measured on rtx, 2027-01-01: linking all the CPU's programs as one took over 20 minutes.
		lto: defines.length > 0 ? LtoMode.None : null,
		trimpath: true,
	});
	builtTogether.set(key, made);
	return made;
}

function builtAlone(check: Check, defines: string[]): Executable {
	return executable({
		entry: path(`../../tests/integration/${check.name}.ms`),
		defines: [...(check.defines ?? []), ...defines],
		optimize: (check.release ?? false) ? Optimize.ReleaseSafe : Optimize.Debug,
		trimpath: true,
	});
}

export function judged(check: Check, inputs: LazyPath[], screen: Screen): BuildNode[] {
	const alone = (check.alone ?? false) || check.defines != null;
	if (!alone && !(programsText.ok && programsText.value.includes(`import("./${check.name}")`))) {
		throw new Error(`${check.name} has a row, so tests/integration/programs.ms has to import it`);
	}
	const defines = screen.defines ?? [];
	// Every pixel of a build into memory is this program's own work, minutes of it unoptimised.
	const released = (check.release ?? false) || defines.length > 0;
	const program = alone
		? builtAlone({ ...check, release: released }, defines)
		: together(released, defines);
	const named = alone ? [] : [`VOID_PROGRAM=${check.name}`];
	return check.runs.map((run: Run): BuildNode => {
		const picked: Run = { ...run, env: [...named, ...(run.env ?? [])] };
		const command = judgeCommand(picked, inputs, screen, alone ? check.name : "run", JUDGE);
		addExpectations(command, program, picked);
		return command;
	});
}

// answers <accepts|refuses> <exit> <printed> <wanted exit> <count> <counted> <line> [<never>]
const FAKE_RUNS =
	'judge=$1 fake=$2/fake; mkdir -p "$2"; bad=0; ' +
	'printf \'#!/bin/bash\\nprintf "%%b\\\\n" "$SAYS"; exit "$ENDS"\\n\' > "$fake"; chmod +x "$fake"; ' +
	'answers() { got=refuses; ! SAYS=$3 ENDS=$2 bash -c "$judge" judge "$4" "$5" "$6" "${8:-}" "$fake" "$7" > /dev/null || got=accepts; ' +
	'[ $got = "$1" ] || { bad=1; echo "the judge $got exit $2 saying [$3], wanting exit $4, $5 of [$6], a line [$7]"; }; }; ' +
	"answers accepts 1 'FAIL quad' 1 0 '' '^FAIL quad'; " +
	"answers refuses 0 'FAIL quad' 1 0 '' '^FAIL quad'; " +
	"answers refuses 2 'FAIL quad' 1 0 '' '^FAIL quad'; " +
	"answers refuses 1 'FAIL load' 1 0 '' '^FAIL quad'; " +
	"answers accepts 3 'FAIL quad' '!0' 0 '' '^FAIL quad'; " +
	"answers refuses 0 'FAIL quad' '!0' 0 '' '^FAIL quad'; " +
	"answers accepts 0 'PASS a\\nPASS b' 0 2 '^PASS' ''; " +
	"answers refuses 0 'PASS a' 0 2 '^PASS' ''; " +
	"answers refuses 0 'PASS a\\nPASS b\\nPASS c' 0 2 '^PASS' ''; " +
	"answers accepts 1 'FAIL quad' any 0 '' '^FAIL quad'; " +
	"answers refuses 1 'FAIL quad' any 0 '' '^PASS quad'; " +
	"answers refuses 0 'PASS a\\nLEAK b' 0 0 '' '^PASS a' '^LEAK'; " +
	"answers accepts 0 'PASS a' 0 0 '' '^PASS a' '^LEAK'; " +
	"answers refuses 0 'the device was removed for 0x887a0006\\nPASS a' 0 0 '' '^PASS a'; " +
	"answers refuses 1 'the device was removed for 0x887a0006\\nFAIL a' '!0' 0 '' '^FAIL a'; " +
	"answers accepts 0 'the device was removed for 0x887a0005\\nPASS a' 0 0 '' 'the device was removed for 0x887a0005'; " +
	"exit $bad";

export function judgeAnswers(): BuildNode {
	const command = systemCommand(["bash", "-c", FAKE_RUNS, "judge", JUDGE], {
		env: { VOID_XVFB: "" },
		expectExitCode: 0,
		description: "the judge refuses a wrong exit, another line, a wrong count and a reset GPU",
	});
	const _dir = command.addPrefixedOutputDirectoryArg("", "judge");
	return command;
}
