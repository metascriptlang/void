// FBX for loadModelFile. An app that loads one calls useFbx() before it does, so that one that does
// not carries no reader, as with useDraco and useMeshopt.

import { readFbx } from "./fbxModel";
import { readFbxWith } from "./modelDocument";

export function useFbx(): void { readFbxWith(readFbx); }
