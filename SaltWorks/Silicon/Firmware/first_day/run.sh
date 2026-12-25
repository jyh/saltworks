#!/bin/bash
# run.sh TILE_REPOSITORY WORKDIR — first_day.py against the submitted Verilog.
# TILE_REPOSITORY is a clone of github.com/jyh/tt-neural-dataflow-fabric. The files are read at the submitted
# commit, whatever is checked out there; nothing is fetched. It needs git, iverilog and python3.
set -eu -o pipefail
[ $# -eq 2 ] || { echo "usage: run.sh TILE_REPOSITORY WORKDIR"; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
COMMIT=01e19f7ef1d1c68255ea424265251c0a377e4b7e
mkdir -p "$2"

# the list `source_files:` of info.yaml, then the models of the cells that the sources name
names=$(git -C "$1" show "$COMMIT:info.yaml" |
  sed -n '/source_files:/,/^[^ -]*[a-z_]*:/s/^ *- *"\(.*\.v\)".*/src\/\1/p')
files=()
for f in $names test/sky130_models.v; do
  git -C "$1" show "$COMMIT:$f" > "$2/$(basename "$f")"
  files+=("$2/$(basename "$f")")
done
[ ${#files[@]} -eq 9 ] || { echo "expected 8 source files and the cell models, found ${#files[@]}"; exit 2; }

iverilog -g2012 -o "$2/pins.vvp" -s pins "$HERE/pins.v" "${files[@]}"
exec python3 "$HERE/first_day.py" "$2/pins.vvp"
