#!/usr/bin/env bats

load test_helper

setup() {
  setup_mock_printer_env
}

@test "diagnose reports ProductLogs ErrorLog blocks without XML residue" {
  printf 'ready\n' > "${MOCK_STATE_DIR}/status_mode"
  printf 'single-line-error\n' > "${MOCK_STATE_DIR}/product_logs_mode"

  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --output-dir "$MOCK_OUTPUT_DIR"

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "ProductStatusDyn status-category: ready"
  assert_output_contains "$output" "ProductLogsDyn hidden error log:"
  assert_output_contains "$output" "paper jam & cover open"
  assert_output_contains "$output" "Print engine: degraded (hidden HP error log is non-empty)"
  assert_output_contains "$output" "Hidden HP errors were found in ProductLogsDyn.xml."
  assert_output_not_contains "$output" "</pldyn:ErrorLog>"
  assert_file_not_exists "${MOCK_STATE_DIR}/last_job_cancel_payload.xml"
  assert_file_not_exists "${MOCK_STATE_DIR}/last_eprint_put_payload.xml"
}

@test "diagnostics rejects repair actions after the split" {
  for repair_flag in --execute --fix; do
    run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 "$repair_flag"

    [ "$status" -eq 2 ]
    assert_output_contains "$output" "repair actions are available in repair.sh"
  done
}

@test "diagnostics rejects hidden repair flags as unknown options" {
  for repair_flag in --soft-reset-pjl --experimental-clear-jobs --cancel-connecting; do
    run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 "$repair_flag"

    [ "$status" -eq 2 ]
    assert_output_contains "$output" "Unknown option: $repair_flag"
  done
}

@test "diagnostics help keeps the read-only contract" {
  run "$SCRIPT_UNDER_TEST" --help

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "./diagnostics.sh diagnose [options]"
  assert_output_not_contains "$output" "./repair.sh [options]"
}

@test "diagnostics plain output is stable" {
  printf 'ready\n' > "${MOCK_STATE_DIR}/status_mode"
  printf 'single-line-error\n' > "${MOCK_STATE_DIR}/product_logs_mode"

  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain

  [ "$status" -eq 0 ]
  assert_output_equals_file "$output" "${BATS_TEST_DIRNAME}/fixtures/plain-diagnostics.expected"
}

@test "repair help is the default" {
  run "$REPAIR_SCRIPT_UNDER_TEST"

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "./repair.sh --execute [options]"
  assert_output_contains "$output" "--execute, --fix"
  assert_output_not_contains "$output" "--soft-reset-pjl"
  assert_output_not_contains "$output" "--experimental-clear-jobs"
  assert_output_not_contains "$output" "--cancel-connecting"
}

@test "repair help keeps the mutation contract" {
  run "$REPAIR_SCRIPT_UNDER_TEST" --help

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "./repair.sh --execute [options]"
  assert_output_contains "$output" "./repair.sh --fix [options]"
  assert_output_not_contains "$output" "./diagnostics.sh diagnose [options]"
  assert_output_not_contains "$output" "--soft-reset-pjl"
  assert_output_not_contains "$output" "--experimental-clear-jobs"
  assert_output_not_contains "$output" "--cancel-connecting"
}

@test "repair rejects internal-only repair flags" {
  for repair_flag in --soft-reset-pjl --experimental-clear-jobs --cancel-connecting; do
    run "$REPAIR_SCRIPT_UNDER_TEST" "$repair_flag"

    [ "$status" -eq 2 ]
    assert_output_contains "$output" "Unknown option: $repair_flag"
  done
}

@test "repair execute and fix aliases run the full repair recipe" {
  for repair_flag in --execute --fix; do
    printf 'processing\n' > "${MOCK_STATE_DIR}/job_list_mode"
    printf 'warning\n' > "${MOCK_STATE_DIR}/status_mode"
    printf 'registered\n' > "${MOCK_STATE_DIR}/eprint_mode"
    printf 'connectNowWarning\n' > "${MOCK_STATE_DIR}/subscription_status"

    run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 "$repair_flag" --output-dir "$MOCK_OUTPUT_DIR"

    [ "$status" -eq 0 ]
    assert_output_contains "$output" "Soft PJL reset sent:"
    assert_output_contains "$output" "Found processing jobs:"
    assert_output_contains "$output" "PUT /Jobs/JobList/10 -> 200"
    assert_output_contains "$output" "Cancel connecting action sent:"
    assert_output_contains "$output" "Cancel connecting HTTP code: 200"
    [ -f "${MOCK_STATE_DIR}/last_nc_args.txt" ]
    [ -f "${MOCK_STATE_DIR}/last_job_cancel_payload.xml" ]
    [ -f "${MOCK_STATE_DIR}/last_eprint_put_payload.xml" ]
  done
}

@test "repair plain output is stable" {
  printf 'processing\n' > "${MOCK_STATE_DIR}/job_list_mode"

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --plain

  [ "$status" -eq 0 ]
  assert_output_equals_file "$output" "${BATS_TEST_DIRNAME}/fixtures/plain-repair-execute.expected"
}

@test "repair execute saves the full recipe raw captures" {
  printf 'processing\n' > "${MOCK_STATE_DIR}/job_list_mode"

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --output-dir "$MOCK_OUTPUT_DIR"

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "Found processing jobs:"
  assert_output_contains "$output" "/Jobs/JobList/10"
  assert_output_contains "$output" "PUT /Jobs/JobList/10 -> 200"
  assert_output_contains "$output" "Cancel connecting action sent:"
  assert_output_contains "$output" "Soft PJL reset sent:"
  [ -f "${MOCK_OUTPUT_DIR}/07-soft-reset-pjl.txt" ]
  [ -f "${MOCK_OUTPUT_DIR}/48-experimental-clear-jobs.txt" ]
  [ -f "${MOCK_OUTPUT_DIR}/49-post-action-jobs-joblist.xml" ]
  [ -f "${MOCK_OUTPUT_DIR}/50-post-action-product-status.xml" ]
  [ -f "${MOCK_OUTPUT_DIR}/51-post-action-ipp-attributes.txt" ]
  [ -f "${MOCK_OUTPUT_DIR}/52-cancel-connecting-pre-eprint-config.xml" ]
  [ -f "${MOCK_OUTPUT_DIR}/53-cancel-connecting-pre-product-status.xml" ]
  [ -f "${MOCK_OUTPUT_DIR}/54-cancel-connecting-pre-subscription.xml" ]
  [ -f "${MOCK_OUTPUT_DIR}/55-cancel-connecting-http-response.txt" ]
  [ -f "${MOCK_OUTPUT_DIR}/56-cancel-connecting-post-eprint-config.xml" ]
  [ -f "${MOCK_OUTPUT_DIR}/57-cancel-connecting-post-product-status.xml" ]
  [ -f "${MOCK_OUTPUT_DIR}/58-cancel-connecting-post-subscription.xml" ]
  assert_file_contains "${MOCK_OUTPUT_DIR}/48-experimental-clear-jobs.txt" "Found processing jobs:"
  assert_file_contains "${MOCK_OUTPUT_DIR}/49-post-action-jobs-joblist.xml" "<j:JobState>Completed</j:JobState>"
  assert_file_contains "${MOCK_OUTPUT_DIR}/52-cancel-connecting-pre-eprint-config.xml" "<ep:RegistrationState>registered</ep:RegistrationState>"
  assert_file_contains "${MOCK_OUTPUT_DIR}/53-cancel-connecting-pre-product-status.xml" "<pscat:StatusCategory>subscribedPagesLow</pscat:StatusCategory>"
  assert_file_contains "${MOCK_OUTPUT_DIR}/55-cancel-connecting-http-response.txt" "http_code=200"
  assert_file_contains "${MOCK_OUTPUT_DIR}/56-cancel-connecting-post-eprint-config.xml" "<ep:RegistrationState>unregistered</ep:RegistrationState>"
  assert_file_contains "${MOCK_OUTPUT_DIR}/57-cancel-connecting-post-product-status.xml" "<pscat:StatusCategory>ready</pscat:StatusCategory>"
}

@test "diagnose takes the host from an ipp:// device URI" {
  set_mock_device_uri "ipp://hp-ipp-printer.local:631/ipp/print"

  run "$SCRIPT_UNDER_TEST" --plain

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "host=hp-ipp-printer.local"
  assert_output_contains "$output" "ipv4=192.0.2.25"
}

@test "the host is found behind socket and user@ queue addresses" {
  for uri in "socket://192.0.2.99:9100" "ipp://someone:example@192.0.2.99:631/ipp/print" "ipp://192.0.2.99?user=me@192.0.2.50"; do
    setup_mock_printer_env
    set_mock_device_uri "$uri"

    run "$SCRIPT_UNDER_TEST" --plain
    [ "$status" -eq 0 ]
    assert_output_contains "$output" "host=192.0.2.99"
    assert_output_contains "$output" "print_engine_health=active"

    run "$PROVE_PRINT_UNDER_TEST"
    [ "$status" -eq 0 ]
    [ "$(tail -n 1 "${MOCK_STATE_DIR}/ipp_uris.txt")" = "ipp://192.0.2.99/ipp/print" ]
  done
}

# An lpd address is often a shared print server, which a repair must not reset.
@test "the address of an lpd queue is used only when --host names it" {
  setup_mock_printer_env
  set_mock_device_uri "lpd://192.0.2.99/queue"

  run "$SCRIPT_UNDER_TEST" --plain
  [ "$status" -eq 0 ]
  assert_output_contains "$output" "host=unknown"

  run "$REPAIR_SCRIPT_UNDER_TEST" --execute
  [ "$status" -eq 1 ]
  assert_output_contains "$output" "ERROR: No printer address was found from the queue, so nothing was repaired. Name the printer with --host."
  assert_file_not_exists "${MOCK_STATE_DIR}/last_nc_args.txt"

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.99 --execute
  assert_file_contains "${MOCK_STATE_DIR}/last_nc_args.txt" "192.0.2.99 9100"
}

@test "a queue with an IPv6 address in brackets gives no host, not a broken one" {
  for uri in "socket://[2001:db8::1]:9100" "lpd://[2001:db8::1]/queue" "ipp://someone:example@[2001:db8::1]:631/ipp/print"; do
    setup_mock_printer_env
    set_mock_device_uri "$uri"

    run "$SCRIPT_UNDER_TEST" --plain
    [ "$status" -eq 0 ]
    assert_output_contains "$output" "host=unknown"

    run "$REPAIR_SCRIPT_UNDER_TEST" --execute
    [ "$status" -eq 1 ]
    assert_output_contains "$output" "ERROR: No printer address was found from the queue, so nothing was repaired. Name the printer with --host."
    assert_file_not_exists "${MOCK_STATE_DIR}/last_nc_args.txt"
  done
}

@test "a signal during the reset stops the repair before the next step" {
  cat > "${MOCK_BIN}/nc" <<'MOCK'
#!/usr/bin/env bash
kill -s "$REPAIR_SIGNAL" "$REPAIR_PID"
MOCK

  for signal_case in INT:130 TERM:143; do
    export REPAIR_SIGNAL="${signal_case%%:*}"
    rm -f "${MOCK_STATE_DIR}/last_eprint_put_payload.xml"

    # repair.sh execs, so the pid perl exports stays the pid of the repair.
    run perl -e '$SIG{INT} = "DEFAULT"; $ENV{REPAIR_PID} = $$; exec @ARGV' \
      "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --plain

    [ "$status" -eq "${signal_case##*:}" ]
    assert_file_not_exists "${MOCK_STATE_DIR}/last_eprint_put_payload.xml"
  done
}

@test "every repair PUT has a time limit" {
  set_mock_state job_list_mode processing
  mv "${MOCK_BIN}/curl" "${MOCK_BIN}/curl.mock"
  cat > "${MOCK_BIN}/curl" <<'MOCK'
#!/usr/bin/env bash
case " $* " in
  *" -X PUT "*)
    case " $* " in
      *" --max-time "*) echo limited ;;
      *) echo unlimited ;;
    esac >> "${MOCK_PRINTER_STATE_DIR}/put_limits.txt"
    ;;
esac
exec "$0.mock" "$@"
MOCK
  chmod +x "${MOCK_BIN}/curl"

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --plain

  [ "$status" -eq 0 ]
  # One ePrint PUT and one job-cancel PUT.
  [ "$(cat "${MOCK_STATE_DIR}/put_limits.txt")" = $'limited\nlimited' ]
}

@test "repair does not send a job cancel to a host named in the job URL" {
  set_mock_state job_list_mode processing
  sed -i.bak 's#<j:JobUrl>/Jobs#<j:JobUrl>@other-host/Jobs#' "${MOCK_BIN}/curl"

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute

  [ "$status" -eq 1 ] # the job is still there
  assert_file_not_exists "${MOCK_STATE_DIR}/last_job_cancel_payload.xml"
  assert_output_contains "$output" "Skipped job URL that is not a plain path on the printer: @other-host/Jobs/JobList/10"
}

@test "a job URL that curl would expand into many requests is skipped" {
  set_mock_state job_list_mode processing
  sed -i.bak 's#/Jobs/JobList/10</j:JobUrl>#/Jobs/JobList/[1-3]</j:JobUrl>#' "${MOCK_BIN}/curl"
  mv "${MOCK_BIN}/curl" "${MOCK_BIN}/curl.mock"
  cat > "${MOCK_BIN}/curl" <<'MOCK'
#!/usr/bin/env bash
request=" $* "
echo "${request//$'\n'/ }" >> "${MOCK_PRINTER_STATE_DIR}/curl_args.txt"
exec "$0.mock" "$@"
MOCK
  chmod +x "${MOCK_BIN}/curl"

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute

  [ "$status" -eq 1 ] # the job is still there
  assert_file_not_exists "${MOCK_STATE_DIR}/last_job_cancel_payload.xml"
  assert_output_contains "$output" "Skipped job URL that is not a plain path on the printer: /Jobs/JobList/[1-3]"
  # Reads and the web services PUT alike. This run does not reach http_status.
  assert_file_contains "${MOCK_STATE_DIR}/curl_args.txt" " -X PUT "
  [ "$(grep -vc -- ' --globoff ' "${MOCK_STATE_DIR}/curl_args.txt")" -eq 0 ]
}

@test "an empty option value is refused, so repair cannot fall back to the default printer" {
  for value in "" " "; do
    run "$REPAIR_SCRIPT_UNDER_TEST" --host "$value" --execute --plain

    [ "$status" -ne 0 ]
    assert_output_contains "$output" "--host requires a value"
    assert_file_not_exists "${MOCK_STATE_DIR}/last_nc_args.txt"
  done
}
