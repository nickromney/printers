#!/usr/bin/env bats
#
# The vendored mutation runner deletes its report directory on every run.

setup() {
  RUNNER="${BATS_TEST_DIRNAME}/../../scripts/mutation-test.sh"
  # Keep the default report directory out of this checkout.
  export REPO_ROOT="${BATS_TEST_TMPDIR}/repo"
  REPORTS="${BATS_TEST_TMPDIR}/reports"
  mkdir -p "$REPO_ROOT" "$REPORTS"
  printf '#!/usr/bin/env bash\n[ "$1" -eq 1 ] && echo one\n' > "${REPO_ROOT}/sample.sh"
  printf '@test "sample" { run bash "%s" 1; [ "$output" = one ]; }\n' "${REPO_ROOT}/sample.sh" > "${REPO_ROOT}/sample.bats"
}

run_runner() {
  run "$RUNNER" --script "${REPO_ROOT}/sample.sh" --bats "${REPO_ROOT}/sample.bats" --no-fail --report-dir "$REPORTS" "$@"
}

@test "the mutation runner refuses a report directory that holds something else" {
  printf 'keep\n' > "${REPORTS}/notes.txt"

  for mode in --dry-run --execute ""; do
    # shellcheck disable=SC2086 # no mode at all is a preview too
    run_runner $mode
    [ "$status" -eq 2 ]
    [[ "$output" == *"does not hold an earlier run; nothing was deleted"* ]]
    [ "$(cat "${REPORTS}/notes.txt")" = "keep" ]
  done

  REPORTS="${REPORTS}/notes.txt"
  run_runner --dry-run
  [ "$status" -eq 2 ]
  [ "$(cat "$REPORTS")" = "keep" ]
}

@test "the mutation runner refuses an earlier run that something was added to" {
  run_runner --dry-run
  [ "$status" -eq 0 ]

  for added in notes.txt .hidden mutants/notes.txt mutants/0001.sh.orig; do
    printf 'keep\n' > "${REPORTS}/${added}"
    for mode in --dry-run --execute; do
      run_runner "$mode"
      [ "$status" -eq 2 ]
      [[ "$output" == *"holds ${added}, which this runner did not write; nothing was deleted"* ]]
      [ "$(cat "${REPORTS}/${added}")" = "keep" ]
      [ -s "${REPORTS}/manifest.tsv" ]
    done
    rm "${REPORTS}/${added}"
  done

  # A folder under a name that the runner uses for a file.
  mkdir "${REPORTS}/report.md"
  run_runner --dry-run
  [ "$status" -eq 2 ]
  [ -d "${REPORTS}/report.md" ]
}

@test "the mutation runner replaces an empty report directory or an earlier run" {
  for mode in --dry-run --dry-run --execute --dry-run; do
    run_runner "$mode"
    [ "$status" -eq 0 ]
    [ -s "${REPORTS}/manifest.tsv" ]
  done
}
