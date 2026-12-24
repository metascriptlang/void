// T4 entry: the text scene swept through zoom and a full turn, built with -d:voidSdfText, for the
// SDF pages, generations and steady-state rasterizations (docs/VOID2D.md P6 "SDF text").

import { benchInit, benchFrame, BenchKind } from "../../src/examples/bench2d";
import { voidRunConfigured } from "../harness/window";

function init(): void { benchInit(BenchKind.TextSdf); }

voidRunConfigured(1280, 720, 1, 0, init, benchFrame);
