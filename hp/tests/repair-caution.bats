#!/usr/bin/env bats
#
# When it is not certain that something is broken, do nothing that cannot be
# put back, and say what was not known.

load test_helper

setup() {
  setup_mock_printer_env
}

# Make the stand-in for TOOL run SNIPPET first; it sees the original arguments.
before() {
  mv "${MOCK_BIN}/$1" "${MOCK_BIN}/$1.mock"
  # shellcheck disable=SC2016 # expanded by the stand-in
  printf '#!/usr/bin/env bash\n%s\nexec "$0.mock" "$@"\n' "$2" > "${MOCK_BIN}/$1"
  chmod +x "${MOCK_BIN}/$1"
}

set_mock_reasons() {
  sed -i.bak "s/reasons=\"none\"/reasons=\"$1\"/" "${MOCK_BIN}/ipptool"
}

# Serve one HP job list per line of job_lists.txt, the last one for ever.
# Each line holds NUMBER:CATEGORY:STATE entries; cancel requests are recorded.
serve_job_lists() {
  printf '%s\n' "$@" > "${MOCK_STATE_DIR}/job_lists.txt"
  # shellcheck disable=SC2016 # expanded by the stand-in
  before curl 'lists="${MOCK_PRINTER_STATE_DIR}/job_lists.txt"
case "$*" in
  *" -X PUT "*/Jobs/JobList/*) echo "${*: -1}" >> "${MOCK_PRINTER_STATE_DIR}/cancelled.txt"; printf 200; exit 0 ;;
  */Jobs/JobList)
    echo "<j:JobList>"
    for job in $(head -n 1 "$lists"); do
      IFS=: read -r number category state <<< "$job"
      printf "<j:Job>\n<j:JobUrl>/Jobs/JobList/%s</j:JobUrl>\n" "$number"
      [ -z "$category" ] || printf "<j:JobCategory>%s</j:JobCategory>\n" "$category"
      printf "<j:JobState>%s</j:JobState>\n</j:Job>\n" "$state"
    done
    echo "</j:JobList>"
    [ "$(wc -l < "$lists")" -le 1 ] || sed -i.bak 1d "$lists"
    exit 0 ;;
esac'
}

resets_sent() {
  grep -c . "${MOCK_STATE_DIR}/resets.txt"
}

count_resets() {
  # shellcheck disable=SC2016 # expanded by the stand-in
  before nc 'echo reset >> "${MOCK_PRINTER_STATE_DIR}/resets.txt"'
}

# ---- what counts as stuck ----

@test "lucky leaves a printing printer alone despite an old error log and a ready HP status" {
  set_mock_state status_mode ready
  set_mock_state product_logs_mode single-line-error
  set_mock_state ipp_state processing
  set_mock_state job_list_mode processing

  run "$LUCKY_UNDER_TEST"

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "The printer was left alone: IPP says a job is printing"
  assert_output_contains "$output" "repair.sh --execute"
  assert_file_not_exists "${MOCK_STATE_DIR}/last_nc_args.txt"

  set_mock_state job_list_mode empty
  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain
  assert_output_contains "$output" "print_engine_health=active"
}

@test "an error log is not acted on when nothing shows whether a job is printing" {
  set_mock_state status_mode ready
  set_mock_state product_logs_mode single-line-error
  printf '#!/usr/bin/env bash\nexit 1\n' > "${MOCK_BIN}/ipptool"
  before curl 'case "$*" in */Jobs/JobList) exit 28 ;; esac'

  run "$LUCKY_UNDER_TEST"

  assert_output_contains "$output" "could not tell whether a job is printing"
  assert_file_not_exists "${MOCK_STATE_DIR}/last_nc_args.txt"
}

@test "only a job of category Print can be stuck, and any other is named" {
  set_mock_state status_mode ready
  for category in Copy FaxRecieve FaxUpload Scan ""; do
    [ ! -e "${MOCK_BIN}/curl.mock" ] || mv "${MOCK_BIN}/curl.mock" "${MOCK_BIN}/curl"
    serve_job_lists "11:${category}:Processing"

    run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain
    assert_output_contains "$output" "print_engine_health=active"
    assert_output_contains "$output" "/Jobs/JobList/11 (${category:-no category})"

    run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --plain
    [ "$status" -eq 0 ]
    assert_output_contains "$output" "repair_skipped=soft-reset-pjl"
    assert_output_contains "$output" "repair_skipped=experimental-clear-jobs"
    assert_output_contains "$output" "/Jobs/JobList/11 (${category:-no category})"
    assert_file_not_exists "${MOCK_STATE_DIR}/cancelled.txt"
    assert_file_not_exists "${MOCK_STATE_DIR}/last_nc_args.txt"
  done
}

@test "a printer waiting for a person says what it needs and is not repaired" {
  set_mock_state status_mode ready
  set_mock_state product_logs_mode single-line-error
  set_mock_state job_list_mode processing
  set_mock_state ipp_state stopped
  cp "${MOCK_BIN}/ipptool" "${TEST_ROOT}/ipptool"

  for case in "media-empty-error=load paper" "media-low-warning,cover-open=close the cover" \
    "media-jam-error=clear the paper jam" "marker-supply-empty-error=replace the empty ink or toner" \
    "none=check its display"; do
    cp "${TEST_ROOT}/ipptool" "${MOCK_BIN}/ipptool"
    set_mock_reasons "${case%%=*}"
    run "$LUCKY_UNDER_TEST"

    [ "$status" -eq 0 ]
    assert_output_contains "$output" "The printer needs attention: ${case#*=}"
    assert_file_not_exists "${MOCK_STATE_DIR}/last_nc_args.txt"
  done
}

@test "a full spool while IPP shows the job printing is not stuck" {
  set_mock_state status_mode ready
  set_mock_state ipp_mode spool-full
  set_mock_state job_list_mode processing

  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain

  assert_output_contains "$output" "print_engine_health=active"
}

@test "a job named like a processing job does not make the printer look busy" {
  set_mock_state status_mode ready
  set_mock_state ipp_mode spool-full
  sed -i.bak -e 's/= report.pdf/= job-state=processing/' -e 's/job-state (enum) = processing/job-state (enum) = pending/' "${MOCK_BIN}/ipptool"

  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain

  assert_output_contains "$output" "print_engine_health=stuck"
}

# ---- web services ----

@test "a connection that drops because of the reset is not a reason to turn web services off" {
  set_mock_state signaling_state connected
  set_mock_state subscription_status active
  # shellcheck disable=SC2016 # expanded by the stand-in
  before nc 'echo disconnected > "${MOCK_PRINTER_STATE_DIR}/signaling_state"'

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --plain

  [ "$status" -eq 0 ]
  assert_file_not_exists "${MOCK_STATE_DIR}/last_eprint_put_payload.xml"
  assert_output_contains "$output" "repair_skipped_reason=cancel-connecting: they are connected"
}

@test "a signaling state that is not reported leaves web services on" {
  sed -i.bak '/<ep:SignalingConnectionState>/d' "${MOCK_BIN}/curl"

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --plain

  [ "$status" -eq 0 ]
  assert_file_not_exists "${MOCK_STATE_DIR}/last_eprint_put_payload.xml"
  assert_output_contains "$output" "cancel-connecting: their state is not clear (registration registered, XMPP connected, signaling not reported)"
  assert_output_contains "$output" "cloud_health=unknown"
}

@test "web services state that cannot be read is a failed step" {
  before curl 'case "$*" in *ePrintConfigDyn.xml) exit 28 ;; esac'

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --plain

  [ "$status" -eq 1 ]
  assert_output_contains "$output" "repair_failed=cancel-connecting"
}

@test "a printer without a web services page is not a failed step" {
  before curl 'case "$*" in *http_code*ePrintConfigDyn.xml) printf 404; exit 0 ;; *ePrintConfigDyn.xml) echo "<html>Not Found</html>"; exit 0 ;; esac'

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --plain

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "repair_skipped=cancel-connecting"
}

@test "web services still on after an accepted request are a failed step" {
  before curl 'case " $* " in *" -X PUT "*ePrintConfigDyn.xml*) printf 200; exit 0 ;; esac'

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --plain

  [ "$status" -eq 1 ]
  assert_output_contains "$output" "repair_failed=cancel-connecting"
}

# ---- cancelled jobs ----

@test "the next job in line is not taken for the cancelled one" {
  count_resets
  serve_job_lists "10:Print:Processing" "10:Print:Processing" "10:Print:Canceled 11:Print:Processing"

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --plain

  [ "$status" -eq 0 ]
  [ "$(resets_sent)" -eq 1 ]
  [ "$(cat "${MOCK_STATE_DIR}/cancelled.txt")" = "http://192.0.2.25/Jobs/JobList/10" ]
}

@test "a job that starts after the reset is not cancelled" {
  serve_job_lists "10:Print:Processing" "10:Print:Canceled 11:Print:Processing"

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --plain

  [ "$status" -eq 0 ]
  assert_file_not_exists "${MOCK_STATE_DIR}/cancelled.txt"
}

@test "a job that will not cancel gets no second reset while another job runs" {
  count_resets
  serve_job_lists "10:Print:Processing" "10:Print:Processing" "10:Print:Processing 11:FaxRecieve:Processing"

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --plain

  [ "$status" -eq 1 ]
  [ "$(resets_sent)" -eq 1 ]
  assert_output_contains "$output" "repair_failed=experimental-clear-jobs"
}

# ---- telling the user ----

@test "Ctrl-C during a repair says which steps were done and which were not" {
  before curl 'case " $* " in *" -X PUT "*) kill -s INT 0 ;; esac'

  for script in "$REPAIR_SCRIPT_UNDER_TEST --execute" "$LUCKY_UNDER_TEST"; do
    set_mock_state job_list_mode processing
    # shellcheck disable=SC2086 # script plus its option
    run perl -e 'setpgrp; $SIG{INT} = "DEFAULT"; exec @ARGV' $script --host 192.0.2.25

    [ "$status" -eq 130 ]
    assert_output_contains "$output" "Repair interrupted. Done: soft-reset-pjl. Stopped during cancel-connecting, which may or may not have taken effect. Not done: experimental-clear-jobs."
  done
}

@test "Ctrl-C before the first repair step says nothing was changed" {
  before curl 'kill -s INT 0'

  run perl -e 'setpgrp; $SIG{INT} = "DEFAULT"; exec @ARGV' "$REPAIR_SCRIPT_UNDER_TEST" --execute --host 192.0.2.25

  [ "$status" -eq 130 ]
  assert_output_contains "$output" "Repair interrupted before the first step. Nothing was changed."
}

@test "lucky names the failed repair steps, prints the test page and exits 1" {
  set_mock_state job_list_mode processing
  printf '#!/usr/bin/env bash\nexit 1\n' > "${MOCK_BIN}/nc"

  run "$LUCKY_UNDER_TEST"

  [ "$status" -eq 1 ]
  assert_output_contains "$output" "Repair step failed: soft-reset-pjl"
  [ -f "${MOCK_STATE_DIR}/last_lp_file.ps" ]
}

@test "a queue that holds new jobs is held, and lucky does not run cupsenable" {
  set_mock_state status_mode ready
  sed -i.bak 's/is idle.  enabled since/is holding new jobs.  enabled since/' "${MOCK_BIN}/lpstat"

  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain
  assert_output_contains "$output" "mac_queue_health=held"

  run "$LUCKY_UNDER_TEST"
  [ "$status" -eq 0 ]
  assert_output_contains "$output" "sudo cupsenable --release HP_Test_Series__ABC123_"
  assert_output_not_contains "$output" "Everything looks OK."
  assert_file_not_exists "${MOCK_STATE_DIR}/cupsenable_args.txt"
}

@test "recent jobs are split by the computer's own time zone" {
  # shellcheck disable=SC2016 # expanded by the stand-in
  before lpstat 'if [ "$1 ${2:-}" = "-W all" ]; then
  for hours in 20 30; do
    printf "Q-%s nick 10240   %s\n" "$hours" "$(LC_ALL=C date -v-${hours}H "+%a %b %e %H:%M:%S %Y")"
  done
  exit 0
fi'

  for zone in America/Los_Angeles Pacific/Auckland; do
    TZ="$zone" run "$SCRIPT_UNDER_TEST" --host 192.0.2.25
    recent="${output#*Recent jobs (last 24 hours):}"
    recent="${recent%%Older jobs*}"
    assert_output_contains "$recent" "Q-20 "
    assert_output_not_contains "$recent" "Q-30 "
    assert_output_contains "$output" "Q-30 "
  done
}

# ---- both job lists count ----

@test "a failed IPP job query is unknown, never stuck or degraded" {
  set_mock_state status_mode ready
  before ipptool 'case "$*" in *get-jobs.test) echo "ipptool: Unable to connect" >&2; exit 1 ;; esac'

  for fault in left-behind error-log spool; do
    set_mock_state job_list_mode completed
    case "$fault" in
      left-behind) set_mock_state job_list_mode processing ;;
      error-log) set_mock_state product_logs_mode single-line-error ;;
      spool) set_mock_state ipp_mode spool-full-no-jobs ;;
    esac
    run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain
    assert_output_contains "$output" "print_engine_health=unknown"
    assert_output_contains "$output" "could not tell whether a job is printing"
  done
}

@test "a job that HP alone calls processing gets a second look before it is stuck" {
  set_mock_state status_mode ready
  export HP_STUCK_RECHECK_SECONDS=7
  printf '#!/usr/bin/env bash\necho "$1" >> "%s/sleeps.txt"\n[ "$1" != 1 ] || exec /bin/sleep 0.25\n' "$MOCK_STATE_DIR" > "${MOCK_BIN}/sleep"

  serve_job_lists "10:Print:Processing" "10:Print:Completed"
  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain
  assert_output_contains "$output" "print_engine_health=healthy"
  assert_file_contains "${MOCK_STATE_DIR}/sleeps.txt" "7"

  printf '%s\n' "10:Print:Processing" "11:Print:Processing" > "${MOCK_STATE_DIR}/job_lists.txt"
  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain
  assert_output_contains "$output" "print_engine_health=active"

  printf '%s\n' "10:Print:Processing" > "${MOCK_STATE_DIR}/job_lists.txt"
  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain
  assert_output_contains "$output" "print_engine_health=stuck"
}

@test "by hand, a reset without a readable job list is announced first" {
  before curl 'case "$*" in */Jobs/JobList) exit 28 ;; esac'
  # The reset fails with a message of its own, so the output shows the order.
  printf '#!/usr/bin/env bash\necho "reset tried" >&2\nexit 1\n' > "${MOCK_BIN}/nc"

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --plain

  [ "$status" -eq 1 ]
  assert_output_contains "$output" "NOTE: The job list could not be read, so the reset may end any job in progress, copies, scans and faxes included."
  assert_output_contains "${output#*faxes included.}" "reset tried"
}

@test "a web service the printer does not list counts as off once it is unregistered" {
  sed -i.bak '/<ep:SipService>/d' "${MOCK_BIN}/curl"

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --plain

  [ "$status" -eq 0 ]
  [ -f "${MOCK_STATE_DIR}/last_eprint_put_payload.xml" ]
  assert_output_not_contains "$output" "repair_failed"
}

@test "plain output never gives one step as both an action and skipped" {
  serve_job_lists "11:Copy:Processing"

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --plain

  assert_output_contains "$output" "repair_skipped=experimental-clear-jobs"
  assert_output_not_contains "$output" "repair_action=experimental-clear-jobs"
}
