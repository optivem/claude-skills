# Sourced by the tests, never run (no .test.sh suffix): a lane's clone in a scratchpad, as lane-clone.sh make leaves it.
# lane_fixture <folder> <run id>: sets main (the main clone, pushed to its origin) and lane (marker: that run), under
# $OPTIVEM_SCRATCH_ROOT. age_tree <folder> <time>: every file and folder gets that modification time.
lane_fixture() {
  mkdir -p "$1"; git init -q --bare -b main "$1/origin.git"; git clone -q "$1/origin.git" "$1/main" 2>/dev/null
  main="$1/main"; git -C "$main" checkout -q -B main
  echo one > "$main/file"; git -C "$main" add file; git -C "$main" -c user.name=t -c user.email=t@t commit -q -m "First"
  git -C "$main" push -q -u origin main 2>/dev/null
  lane="$OPTIVEM_SCRATCH_ROOT/p/s1/scratchpad/r-1"; mkdir -p "${lane%/*}"; git clone -q "$main" "$lane"
  lane="$(cd "$lane" && pwd -P)"
  printf 'path\t%s\nmain\t%s\nrun\t%s\n' "$lane" "$main" "$2" > "$lane/.git/optivem-lane"
}
age_tree() { find "$1" -exec touch -h -d "$2" {} +; }
