#!/usr/bin/env bats
#
# What a printer sends is shown as text: it must not drive the terminal.

load test_helper

ESC=$'\033'
CR=$'\r'

setup() {
  setup_mock_printer_env
  set_mock_state job_list_mode processing
  set_mock_state status_mode ready
}

# Put control characters in the HP answers, and answer a job cancel with TEXT.
serve_hostile_text() {
  printf '%s' "$1" > "${MOCK_STATE_DIR}/put_reply"
  printf '\033[2K\rfake' > "${MOCK_STATE_DIR}/hostile"
  mv "${MOCK_BIN}/curl" "${MOCK_BIN}/curl.mock"
  cat > "${MOCK_BIN}/curl" <<'MOCK'
#!/usr/bin/env bash
state="$MOCK_PRINTER_STATE_DIR"
hostile="$(cat "$state/hostile")"
case "$*" in
  *" -X PUT "*/Jobs/JobList/*)
    while [ "$1" != "-o" ]; do shift; done
    cp "$state/put_reply" "$2"
    printf 200
    ;;
  */Jobs/JobList)
    "$0.mock" "$@" | sed 's#</j:JobList>##'
    printf '<j:Job>\n<j:JobUrl>/Jobs/JobList/11</j:JobUrl>\n<j:JobCategory>Copy%s</j:JobCategory>\n<j:JobState>%s</j:JobState>\n</j:Job>\n</j:JobList>\n' \
      "$hostile" "$(cat "$state/copy_state" 2>/dev/null || echo Processing)"
    ;;
  */DevMgmt/ProductLogsDyn.xml)
    printf '<pldyn:ErrorLog>first %s\nlast \302\233 line</pldyn:ErrorLog>\n' "$hostile"
    ;;
  *) exec "$0.mock" "$@" ;;
esac
MOCK
  chmod +x "${MOCK_BIN}/curl"
}

assert_no_controls() {
  assert_output_not_contains "$1" "$ESC"
  assert_output_not_contains "$1" "$CR"
  assert_output_not_contains "$1" $'\302\233'
}

@test "control characters from the printer are not shown, and raw captures keep them" {
  serve_hostile_text "ok"

  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --output-dir "$MOCK_OUTPUT_DIR"
  [ "$status" -eq 0 ]
  assert_output_contains "$output" "first [2Kfake"
  assert_output_contains "$output" "last ? line"
  assert_output_contains "$output" "category=Copy[2Kfake state=Processing"
  assert_no_controls "$output"
  assert_file_contains "${MOCK_OUTPUT_DIR}/22-product-logs.xml" "first ${ESC}[2K${CR}fake"
  assert_file_contains "${MOCK_OUTPUT_DIR}/47-jobs-joblist.xml" "Copy${ESC}[2K${CR}fake"

  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain
  assert_output_contains "$output" "Copy[2Kfake"
  assert_no_controls "$output"

  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --monitor-printing --samples 1
  assert_output_contains "$output" "hp-error-first-line: first [2Kfake"
  assert_no_controls "$output"

  for script in "$REPAIR_SCRIPT_UNDER_TEST --execute" "$REPAIR_SCRIPT_UNDER_TEST --execute --plain" "$LUCKY_UNDER_TEST"; do
    # shellcheck disable=SC2086 # script plus its options
    run $script --host 192.0.2.25
    assert_output_contains "$output" "Copy[2Kfake"
    assert_no_controls "$output"
  done
}

@test "escape codes spelled out in a printer's reply stay text, and do not cut the log short" {
  serve_hostile_text 'reply \033[2K \c end'
  set_mock_state copy_state Completed

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --output-dir "$MOCK_OUTPUT_DIR"

  assert_no_controls "$output"
  assert_output_contains "$output" 'reply \033[2K \c end'
  # Logged after the reply.
  assert_output_contains "$output" "Fallback soft PJL reset sent"
  assert_file_contains "${MOCK_OUTPUT_DIR}/48-experimental-clear-jobs.txt" 'reply \033[2K \c end'
}

@test "an error that names the printer's host is not shown with control characters" {
  cat > "${MOCK_BIN}/dns-sd" <<'MOCK'
#!/usr/bin/env bash
case "$1" in
  -L) printf 'DATE: ---  HP Test Series [ABC123]._ipp._tcp.local. can be reached at evil\302\233\033[2Kfake.local.:631 (interface 12)\n' ;;
  -G) printf '21:18:29 Add 2 0 %s. 0.0.0.0 108002 No Such Record\n' "$3" ;;
esac
MOCK

  run "$REPAIR_SCRIPT_UNDER_TEST" --execute
  [ "$status" -eq 1 ]
  assert_output_contains "$output" "ERROR: No address was found for evil?[2Kfake.local, so nothing was repaired."
  assert_no_controls "$output"

  run "$PROVE_PRINT_UNDER_TEST" --host $'other\302\233\033[2Kfake.local'
  [ "$status" -eq 2 ]
  assert_output_contains "$output" "ERROR: No print queue on this Mac uses other?[2Kfake.local."
  assert_no_controls "$output"
}

@test "what the printer sends on port 9100 is not shown with control characters" {
  printf '#!/usr/bin/env bash\nprintf "\\033[2K\\rfake"\nexit 1\n' > "${MOCK_BIN}/nc"

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute

  [ "$status" -eq 1 ]
  assert_output_contains "$output" "Repair step failed: soft-reset-pjl ([2Kfake)"
  assert_no_controls "$output"
}
