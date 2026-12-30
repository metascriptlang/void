#!/usr/bin/env bash
# Lays a Neon worktree beside this Void worktree, because Neon reads ../void and a linked worktree
# is not there under that name. Prints the entry's path for scripts/watch-sim.sh.
#   bash scripts/watch-neon-tree.sh <neon worktree> <entry inside it>
set -eu
neon="${1:?a Neon worktree}"
entry="${2:?an entry inside it}"
tree=out/watch-neon
mkdir -p "$tree"
rsync -a --delete --exclude /out --exclude /.git "$neon/" "$tree/neon/"
rsync -a --delete --exclude /out --exclude /.git ./ "$tree/void/"
for sibling in yoga pulse ion; do rsync -a --delete --exclude /out --exclude /.git "$HOME/metascript/$sibling/" "$tree/$sibling/"; done
echo "$tree/neon/$entry"
