#!/usr/bin/env bash
set -euo pipefail
remote='git@github.com:jasonmino-ops/ruleset-a-fixture-fce3be7d.git'
state_ref='refs/heads/m3/state'
release_ref='refs/heads/m3/release'
control_ref='refs/heads/m3/control'

git fetch --no-tags "$remote" "$state_ref" "$release_ref"
get_ref() {
  git ls-remote --exit-code "$remote" "$1" | cut -f1
}
initial_state="$(get_ref "$state_ref")"
initial_release="$(get_ref "$release_ref")"
control="$(get_ref "$control_ref")"
make_commit() {
  git -c user.name='Synthetic fixture' -c user.email='fixture@example.invalid' \
    commit-tree "$(git rev-parse "$1^{tree}")" -p "$1" -m "$2"
}
run_key="${GITHUB_RUN_ID:?}-${GITHUB_RUN_ATTEMPT:?}"
release_a="$(make_commit "$initial_release" "$run_key candidate A")"
release_b="$(make_commit "$initial_release" "$run_key candidate B")"
revocation="$(make_commit "$initial_state" "$run_key revoked prior fixture authorization")"
next_state_a="$(make_commit "$revocation" "$run_key consumed A")"
next_state_b="$(make_commit "$revocation" "$run_key consumed B")"

atomic_publish() {
  git push --atomic \
    --force-with-lease="$state_ref:$1" --force-with-lease="$release_ref:$initial_release" \
    "$remote" "$2:$state_ref" "$3:$release_ref"
}

wrong_control="$(make_commit "$control" "$run_key control write must fail")"
if git push "$remote" "$wrong_control:$control_ref" > /tmp/m3-control-rejection.log 2>&1; then
  echo 'Unexpected control write'; exit 1
fi
grep -E 'GH013|Cannot update this protected ref' /tmp/m3-control-rejection.log
test "$(get_ref "$control_ref")" = "$control"

git push "$remote" "$revocation:$state_ref"
if atomic_publish "$initial_state" "$next_state_a" "$release_a" > /tmp/m3-stale-rejection.log 2>&1; then
  echo 'Unexpected write after revocation'; exit 1
fi
grep -E 'stale info|atomic push failed' /tmp/m3-stale-rejection.log
test "$(get_ref "$state_ref")" = "$revocation"
test "$(get_ref "$release_ref")" = "$initial_release"
echo "Revocation holds: state=$revocation release=$initial_release"

atomic_publish "$revocation" "$next_state_a" "$release_a" > /tmp/m3-a.log 2>&1 &
attempt_a=$!
atomic_publish "$revocation" "$next_state_b" "$release_b" > /tmp/m3-b.log 2>&1 &
attempt_b=$!
set +e
wait "$attempt_a"; result_a=$?
wait "$attempt_b"; result_b=$?
set -e
cat /tmp/m3-a.log /tmp/m3-b.log
observed_release="$(get_ref "$release_ref")"
observed_state="$(get_ref "$state_ref")"
if [[ "$result_a" == 0 && "$result_b" != 0 ]]; then
  test "$observed_release" = "$release_a"
  test "$observed_state" = "$next_state_a"
elif [[ "$result_b" == 0 && "$result_a" != 0 ]]; then
  test "$observed_release" = "$release_b"
  test "$observed_state" = "$next_state_b"
else
  echo "Expected exactly one successful writer: A=$result_a B=$result_b"; exit 1
fi
echo "Atomic winner readback: A=$result_a B=$result_b state=$observed_state release=$observed_release"

if git push --force-with-lease="$release_ref:$observed_release" "$remote" "$initial_release:$release_ref" > /tmp/m3-history-rejection.log 2>&1; then
  echo 'Unexpected history rewrite'; exit 1
fi
grep -E 'GH013|Cannot force-push' /tmp/m3-history-rejection.log
test "$(get_ref "$release_ref")" = "$observed_release"
