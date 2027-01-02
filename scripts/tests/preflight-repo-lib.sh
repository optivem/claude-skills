# Shared set-up of the preflight-repo*.test.sh files of preflight.sh (not a test itself): the temporary folder, the stubs and the helpers.
# The cases are split over several files so they run side by side (optivem/claude-skills#1135). Source it first.
. "$(dirname "$0")/preflight-harness.sh"

gh_repo_stub

fast $stand_ins
