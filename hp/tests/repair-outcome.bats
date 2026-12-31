#!/usr/bin/env bats
#
# What repair.sh touches, and whether it says so honestly.

load test_helper

setup() {
  setup_mock_printer_env
}

# Make the curl stand-in run SNIPPET first; it sees the original arguments.
before_curl() {
  mv "${MOCK_BIN}/curl" "${MOCK_BIN}/curl.mock"
  # shellcheck disable=SC2016 # expanded by the stand-in
  printf '#!/usr/bin/env bash\n%s\nexec "$0.mock" "$@"\n' "$1" > "${MOCK_BIN}/curl"
  chmod +x "${MOCK_BIN}/curl"
}

assert_printer_untouched() {
  assert_file_not_exists "${MOCK_STATE_DIR}/last_nc_args.txt"
  assert_file_not_exists "${MOCK_STATE_DIR}/last_eprint_put_payload.xml"
  assert_file_not_exists "${MOCK_STATE_DIR}/last_job_cancel_payload.xml"
}

@test "repair stops with an error when the host name does not resolve" {
  run "$REPAIR_SCRIPT_UNDER_TEST" --host typo.invalid --execute --plain

  [ "$status" -eq 1 ]
  assert_output_contains "$output" "No address was found for typo.invalid, so nothing was repaired."
  assert_printer_untouched
}

@test "repair still reaches a host that only has an IPv6 address" {
  cat > "${MOCK_BIN}/dns-sd" <<'MOCK'
#!/usr/bin/env bash
cat <<OUT
Timestamp     A/R  Flags         IF  Hostname                               Address                                      TTL
21:18:29.101  Add  40000003      11  six.local.                             FE80:0000:0000:0000:1234:56FF:FE78:9ABC%en0  120
21:18:29.101  Add  40000002      11  six.local.                             0.0.0.0                                      120   No Such Record
OUT
MOCK

  run "$REPAIR_SCRIPT_UNDER_TEST" --host six.local --execute --plain

  [ "$status" -eq 0 ]
  assert_file_contains "${MOCK_STATE_DIR}/last_nc_args.txt" "six.local 9100"
}

@test "repair fails, and does not say the reset was sent, when port 9100 refuses" {
  printf '#!/usr/bin/env bash\nexit 1\n' > "${MOCK_BIN}/nc"

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute
  [ "$status" -eq 1 ]
  assert_output_contains "$output" "Soft PJL reset sent: no, the connection failed"

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --plain
  [ "$status" -eq 1 ]
  assert_output_contains "$output" "repair_failed=soft-reset-pjl"
}

@test "repair fails when the printer refuses to disable web services" {
  # shellcheck disable=SC2016 # expanded by the stand-in
  before_curl 'case " $* " in *" -X PUT "*) printf 403; exit 0 ;; esac'

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --plain

  [ "$status" -eq 1 ]
  assert_output_contains "$output" "cancel_connecting_http_code=403"
  assert_output_contains "$output" "repair_failed=cancel-connecting"
}

@test "repair fails when a job is still processing afterwards" {
  set_mock_state job_list_mode processing
  # shellcheck disable=SC2016 # expanded by the stand-in
  before_curl 'case " $* " in *" -X PUT "*/Jobs/JobList/*) printf 200; exit 0 ;; esac'

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --plain

  [ "$status" -eq 1 ]
  assert_output_contains "$output" "repair_failed=experimental-clear-jobs"
}

@test "repair does not claim there were no stuck jobs when the job list could not be read" {
  # shellcheck disable=SC2016 # expanded by the stand-in
  before_curl 'case "$*" in */Jobs/JobList) echo "curl: (28) Operation timed out" >&2; exit 28 ;; esac'

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute

  [ "$status" -eq 1 ]
  assert_output_contains "$output" "Could not read /Jobs/JobList, so no jobs were cleared."
  assert_output_not_contains "$output" "No processing printer-side jobs found"
}

@test "repair leaves connected web services on, because it cannot register them again" {
  set_mock_state signaling_state connected
  set_mock_state subscription_status inactive

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --plain

  [ "$status" -eq 0 ]
  assert_file_not_exists "${MOCK_STATE_DIR}/last_eprint_put_payload.xml"
  assert_output_contains "$output" "repair_skipped=cancel-connecting"
  assert_output_contains "$output" "eprint_registration_state=registered"
  # The rest of the recipe still runs.
  assert_file_contains "${MOCK_STATE_DIR}/last_nc_args.txt" "192.0.2.25 9100"
}

@test "repair leaves web services alone when already disabled or unreadable" {
  set_mock_state eprint_mode disabled
  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute
  [ "$status" -eq 0 ]
  assert_output_contains "$output" "HP web services left alone: they are already disabled"

  # shellcheck disable=SC2016 # expanded by the stand-in
  before_curl 'case "$*" in *ePrintConfigDyn.xml) exit 28 ;; esac'
  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute
  assert_output_contains "$output" "HP web services left alone: their state could not be read"
  assert_file_not_exists "${MOCK_STATE_DIR}/last_eprint_put_payload.xml"
}

@test "repair disables connected web services when the subscription shows a warning" {
  set_mock_state signaling_state connected

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --plain

  [ "$status" -eq 0 ]
  [ -f "${MOCK_STATE_DIR}/last_eprint_put_payload.xml" ]
}

@test "repair changes nothing when the raw captures cannot be written" {
  printf 'a file\n' > "${TEST_ROOT}/taken"

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --output-dir "${TEST_ROOT}/taken/raw"

  [ "$status" -eq 1 ]
  assert_output_contains "$output" "Cannot write to ${TEST_ROOT}/taken/raw"
  assert_printer_untouched
}
