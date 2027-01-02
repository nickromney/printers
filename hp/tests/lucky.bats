#!/usr/bin/env bats

load test_helper

setup() {
  setup_mock_printer_env
}

@test "lucky finds the printer and reports it in friendly language" {
  run "$LUCKY_UNDER_TEST"

  [ "$status" -eq 0 ]
  # Queue name must appear — confirms auto-detection worked
  assert_output_contains "$output" "HP_Test_Series__ABC123_"
  # Must have sent a test print — confirms the full lucky flow completed
  [ -f "${MOCK_STATE_DIR}/last_lp_file.ps" ]
  # Technical jargon must not be the opening message
  assert_output_not_contains "$output" "ProductStatusDyn"
  assert_output_not_contains "$output" "ePrint"
}

@test "lucky reports printer is healthy without running repair" {
  # Default mock state: status_mode=warning → print_engine_health=active
  # Set status_mode to ready to get a healthy state
  printf 'ready\n' > "${MOCK_STATE_DIR}/status_mode"
  printf 'clean\n' > "${MOCK_STATE_DIR}/product_logs_mode"
  printf 'disabled\n' > "${MOCK_STATE_DIR}/eprint_mode"

  run "$LUCKY_UNDER_TEST"

  [ "$status" -eq 0 ]
  # Should not trigger repair
  assert_output_not_contains "$output" "Soft PJL reset"
  assert_output_not_contains "$output" "Found processing jobs"
  # Should still prove printing works
  assert_output_contains "$output" "test page"
}

@test "lucky runs repair when print engine is not healthy" {
  printf 'processing\n' > "${MOCK_STATE_DIR}/job_list_mode"
  printf 'warning\n' > "${MOCK_STATE_DIR}/status_mode"
  printf 'registered\n' > "${MOCK_STATE_DIR}/eprint_mode"

  # Pass --host explicitly to bypass DNS-SD resolution and make the test reliable.
  # (DNS-SD auto-detection is tested via the diagnostics tests; here we focus on
  # what lucky.sh does when it detects a stuck print engine.)
  run "$LUCKY_UNDER_TEST" --host 192.0.2.25

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "problem"
  [ -f "${MOCK_STATE_DIR}/last_nc_args.txt" ]
}

@test "lucky always sends a test print at the end" {
  run "$LUCKY_UNDER_TEST"

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "test page"
  [ -f "${MOCK_STATE_DIR}/last_lp_file.ps" ]
}

@test "lucky shows a friendly summary of what it found and did" {
  run "$LUCKY_UNDER_TEST"

  [ "$status" -eq 0 ]
  # Should not show technical jargon as the top-level message
  assert_output_not_contains "$output" "ProductStatusDyn"
  assert_output_not_contains "$output" "XMPP"
  assert_output_not_contains "$output" "ePrint"
}

@test "lucky test print PostScript contains both ink directives" {
  run "$LUCKY_UNDER_TEST"

  [ "$status" -eq 0 ]
  [ -f "${MOCK_STATE_DIR}/last_lp_file.ps" ]
  assert_file_contains "${MOCK_STATE_DIR}/last_lp_file.ps" "black ink"
  assert_file_contains "${MOCK_STATE_DIR}/last_lp_file.ps" "colour ink"
}

@test "lucky skips repair for a healthy printer" {
  printf 'ready\n' > "${MOCK_STATE_DIR}/status_mode"
  printf 'disabled\n' > "${MOCK_STATE_DIR}/eprint_mode"

  run "$LUCKY_UNDER_TEST"

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "Everything looks OK."
  assert_output_not_contains "$output" "Found a problem"
  assert_file_not_exists "${MOCK_STATE_DIR}/last_nc_args.txt"
}

@test "lucky distinguishes unavailable printer status from healthy and does not repair" {
  for tool in curl ipptool snmpget snmpwalk; do
    cat > "${MOCK_BIN}/$tool" <<'EOF'
#!/usr/bin/env bash
echo "fixture transport unavailable" >&2
exit 7
EOF
    chmod +x "${MOCK_BIN}/$tool"
  done

  run "$LUCKY_UNDER_TEST" --host 192.0.2.25

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "Printer status could not be read."
  assert_output_not_contains "$output" "Everything looks OK."
  assert_file_not_exists "${MOCK_STATE_DIR}/last_nc_args.txt"
  [ -f "${MOCK_STATE_DIR}/last_lp_file.ps" ]
}

@test "lucky reports the resolved network address and pins later calls to it" {
  printf 'processing\n' > "${MOCK_STATE_DIR}/job_list_mode"

  run "$LUCKY_UNDER_TEST"

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "  Network address: 192.0.2.25"
  assert_file_contains "${MOCK_STATE_DIR}/last_nc_args.txt" "192.0.2.25 9100"
}

@test "lucky does not reset the address of an lpd queue that --host does not name" {
  printf 'processing\n' > "${MOCK_STATE_DIR}/job_list_mode"
  set_mock_device_uri "lpd://192.0.2.99/queue"

  run "$LUCKY_UNDER_TEST"

  [ "$status" -eq 0 ]
  assert_file_not_exists "${MOCK_STATE_DIR}/last_nc_args.txt"
}

@test "lucky passes an explicit host through to repair and prove-print" {
  printf 'processing\n' > "${MOCK_STATE_DIR}/job_list_mode"

  run "$LUCKY_UNDER_TEST" --host 192.0.2.99 --queue HP_Test_Series__ABC123_

  [ "$status" -eq 0 ]
  assert_file_contains "${MOCK_STATE_DIR}/last_nc_args.txt" "192.0.2.99 9100"
  [ "$(tail -n 1 "${MOCK_STATE_DIR}/ipp_uris.txt")" = "ipp://192.0.2.99/ipp/print" ]
}

@test "lucky blames the Mac queue, not a healthy printer, when only the queue is disabled" {
  printf 'ready\n' > "${MOCK_STATE_DIR}/status_mode"
  sed -i.bak 's/is idle.  enabled since/disabled since/' "${MOCK_BIN}/lpstat"

  run "$LUCKY_UNDER_TEST"

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "The printer looks OK, but the print queue on this Mac is disabled."
  assert_output_contains "$output" "Re-enabled the print queue."
  assert_output_not_contains "$output" "Found a problem with the printer"
  assert_output_not_contains "$output" "Repair attempted."
}

@test "lucky still proves printing when repair fails" {
  printf 'processing\n' > "${MOCK_STATE_DIR}/job_list_mode"
  printf '#!/usr/bin/env bash\nexit 1\n' > "${MOCK_BIN}/nc"

  run "$LUCKY_UNDER_TEST" --host 192.0.2.25

  [ "$status" -eq 1 ]
  assert_output_contains "$output" "Repair attempted."
  assert_output_not_contains "$output" "The printer should be ready now."
  [ -f "${MOCK_STATE_DIR}/last_lp_file.ps" ]
}

@test "lucky rejects unknown options" {
  run "$LUCKY_UNDER_TEST" --bogus

  [ "$status" -eq 2 ]
  assert_output_contains "$output" "ERROR: Unknown option: --bogus"
}

@test "Ctrl-C during lucky's repair stops lucky before the test page" {
  printf 'processing\n' > "${MOCK_STATE_DIR}/job_list_mode"
  # Ctrl-C signals the whole foreground process group.
  printf '#!/usr/bin/env bash\nkill -s INT 0\n' > "${MOCK_BIN}/nc"

  run perl -e 'setpgrp; $SIG{INT} = "DEFAULT"; exec @ARGV' "$LUCKY_UNDER_TEST" --host 192.0.2.25

  [ "$status" -eq 130 ]
  assert_file_not_exists "${MOCK_STATE_DIR}/last_eprint_put_payload.xml"
  assert_file_not_exists "${MOCK_STATE_DIR}/last_lp_file.ps"
}

@test "lucky runs repair when IPP reports a full spool" {
  set_mock_state status_mode ready
  set_mock_state ipp_mode spool-full-no-jobs

  run "$LUCKY_UNDER_TEST" --host 192.0.2.25

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "Found a problem with the printer (stuck)"
  [ -f "${MOCK_STATE_DIR}/last_nc_args.txt" ]
}

@test "lucky re-enables a disabled Mac queue without resetting a healthy printer" {
  set_mock_state status_mode ready
  sed -i.bak 's/is idle.  enabled since/disabled since/' "${MOCK_BIN}/lpstat"

  run "$LUCKY_UNDER_TEST"

  [ "$status" -eq 0 ]
  assert_file_contains "${MOCK_STATE_DIR}/cupsenable_args.txt" "HP_Test_Series__ABC123_"
  assert_file_not_exists "${MOCK_STATE_DIR}/last_nc_args.txt"
  assert_file_not_exists "${MOCK_STATE_DIR}/last_eprint_put_payload.xml"
}

@test "lucky both re-enables the queue and repairs a stuck printer" {
  set_mock_state job_list_mode processing
  sed -i.bak 's/is idle.  enabled since/disabled since/' "${MOCK_BIN}/lpstat"

  run "$LUCKY_UNDER_TEST"

  [ "$status" -eq 0 ]
  assert_file_contains "${MOCK_STATE_DIR}/cupsenable_args.txt" "HP_Test_Series__ABC123_"
  [ -f "${MOCK_STATE_DIR}/last_nc_args.txt" ]
}

@test "lucky keeps the queue disabled until every repair action is done" {
  set_mock_state job_list_mode processing
  sed -i.bak 's/is idle.  enabled since/disabled since/' "${MOCK_BIN}/lpstat"
  mv "${MOCK_BIN}/curl" "${MOCK_BIN}/curl.mock"
  cat > "${MOCK_BIN}/curl" <<'MOCK'
#!/usr/bin/env bash
case " $* " in *" -X PUT "*) echo put >> "${MOCK_PRINTER_STATE_DIR}/actions.txt" ;; esac
exec "$0.mock" "$@"
MOCK
  chmod +x "${MOCK_BIN}/curl"
  printf '#!/usr/bin/env bash\necho reset >> "%s/actions.txt"\n' "$MOCK_STATE_DIR" > "${MOCK_BIN}/nc"
  printf '#!/usr/bin/env bash\necho enable >> "%s/actions.txt"\n' "$MOCK_STATE_DIR" > "${MOCK_BIN}/cupsenable"

  run "$LUCKY_UNDER_TEST"

  [ "$status" -eq 0 ]
  # Reset, ePrint PUT, job-cancel PUT, then the queue.
  [ "$(cat "${MOCK_STATE_DIR}/actions.txt")" = $'reset\nput\nput\nenable' ]
}

@test "lucky leaves a disabled queue alone when --host is given" {
  sed -i.bak 's/is idle.  enabled since/disabled since/' "${MOCK_BIN}/lpstat"

  # The first is the queue's own address, which a print server could share.
  for target in 192.0.2.25 192.0.2.99; do
    # The first repair clears the job.
    set_mock_state job_list_mode processing
    run "$LUCKY_UNDER_TEST" --host "$target" --queue HP_Test_Series__ABC123_

    [ "$status" -eq 0 ]
    assert_file_not_exists "${MOCK_STATE_DIR}/cupsenable_args.txt"
    assert_output_contains "$output" "may belong to another printer"
    assert_output_contains "$output" "sudo cupsenable HP_Test_Series__ABC123_"
    # The requested printer is still repaired.
    assert_file_contains "${MOCK_STATE_DIR}/last_nc_args.txt" "$target 9100"
  done
}

@test "lucky says how to re-enable the queue when it cannot" {
  sed -i.bak 's/is idle.  enabled since/disabled since/' "${MOCK_BIN}/lpstat"
  printf '#!/usr/bin/env bash\nexit 1\n' > "${MOCK_BIN}/cupsenable"

  run "$LUCKY_UNDER_TEST"

  assert_output_contains "$output" "sudo cupsenable HP_Test_Series__ABC123_"
  assert_output_not_contains "$output" "Re-enabled the print queue."
  assert_output_not_contains "$output" "Repair attempted."
}

@test "lucky refuses an empty --host and leaves the print queue alone" {
  sed -i.bak 's/is idle.  enabled since/disabled since/' "${MOCK_BIN}/lpstat"

  run "$LUCKY_UNDER_TEST" --host ""

  [ "$status" -eq 2 ]
  assert_output_contains "$output" "ERROR: --host requires a value"
  assert_file_not_exists "${MOCK_STATE_DIR}/last_lp_file.ps"
  assert_file_not_exists "${MOCK_STATE_DIR}/last_nc_args.txt"
}

@test "lucky refuses a blank --host or --queue" {
  for option in --host --queue; do
    run "$LUCKY_UNDER_TEST" "$option" " "
    [ "$status" -eq 2 ]
    assert_output_contains "$output" "ERROR: $option requires a value"
    assert_file_not_exists "${MOCK_STATE_DIR}/last_lp_file.ps"
  done
}

@test "lucky --host refuses before checking or repairing when no queue uses that address" {
  printf 'processing\n' > "${MOCK_STATE_DIR}/job_list_mode"

  run "$LUCKY_UNDER_TEST" --host 192.0.2.99

  [ "$status" -eq 2 ]
  assert_output_contains "$output" "Pass --queue NAME."
  assert_file_not_exists "${MOCK_STATE_DIR}/last_nc_args.txt"
  assert_file_not_exists "${MOCK_STATE_DIR}/last_lp_file.ps"
}

@test "lucky --host checks and prints on the queue for that address" {
  sed -i.bak 's#^device for \$queue: #device for Office: socket://192.0.2.99\ndevice for $queue: #' "${MOCK_BIN}/lpstat"
  sed -i.bak 's#^  "-l -p HP_Test_Series__ABC123_")#  "-l -p Office"|"-W all -o Office"|"-W not-completed -o Office") exit 0 ;;\n&#' "${MOCK_BIN}/lpstat"

  run "$LUCKY_UNDER_TEST" --host 192.0.2.99

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "Found: Office"
  [ "$(cat "${MOCK_STATE_DIR}/last_lp_dest.txt")" = "Office" ]
}

@test "lucky --host with a name that does not resolve changes and prints nothing" {
  sed -i.bak "s#^device for \$queue: #device for Office: ipp://office-printer.invalid/ipp/print\\ndevice for \$queue: #" "${MOCK_BIN}/lpstat"

  run "$LUCKY_UNDER_TEST" --host typo.invalid

  [ "$status" -eq 2 ]
  assert_output_contains "$output" "No print queue on this Mac uses typo.invalid."
  assert_file_not_exists "${MOCK_STATE_DIR}/last_nc_args.txt"
  assert_file_not_exists "${MOCK_STATE_DIR}/last_lp_dest.txt"
}

@test "lucky says when it has turned off HP web services, or may have" {
  set_mock_state job_list_mode processing

  run "$LUCKY_UNDER_TEST"

  [ "$status" -eq 0 ]
  [ -f "${MOCK_STATE_DIR}/last_eprint_put_payload.xml" ]
  assert_output_contains "$output" "HP web services (remote printing, ink subscription) were turned off."
  assert_output_contains "$output" "set them up again at the printer"
  assert_output_not_contains "$output" "ePrint"

  # Now disabled already, so left as they are.
  set_mock_state job_list_mode processing
  run "$LUCKY_UNDER_TEST"
  assert_output_contains "$output" "Repair attempted."
  assert_output_not_contains "$output" "HP web services (remote"

  # A request that the printer refuses.
  set_mock_state job_list_mode processing
  set_mock_state eprint_mode registered
  mv "${MOCK_BIN}/curl" "${MOCK_BIN}/curl.mock"
  cat > "${MOCK_BIN}/curl" <<'MOCK'
#!/usr/bin/env bash
case " $* " in *" -X PUT "*ePrintConfigDyn.xml*) printf 403; exit 0 ;; esac
exec "$0.mock" "$@"
MOCK
  chmod +x "${MOCK_BIN}/curl"
  run "$LUCKY_UNDER_TEST"
  [ "$status" -eq 1 ]
  assert_output_contains "$output" "HP web services (remote printing, ink subscription) may have been turned off."
}

@test "lucky's help says that a repair can turn off HP web services" {
  run "$LUCKY_UNDER_TEST" --help

  assert_output_contains "$output" "turns off HP web services"
  assert_output_contains "$output" "cannot turn them back on"
}

@test "every repair command lucky prints names the printer it checked" {
  sed -i.bak 's#^device for \$queue: #device for Office: socket://192.0.2.99\ndevice for $queue: #' "${MOCK_BIN}/lpstat"
  sed -i.bak 's#^  "-l -p HP_Test_Series__ABC123_")#  "-l -p Office"|"-W all -o Office"|"-W not-completed -o Office") exit 0 ;;\n&#' "${MOCK_BIN}/lpstat"
  set_mock_state ipp_state processing

  for option in "--host 192.0.2.99" "--queue Office"; do
    # shellcheck disable=SC2086 # an option and its value
    run "$LUCKY_UNDER_TEST" $option

    [ "$status" -eq 0 ]
    assert_output_contains "$output" "run this, which ends it: ./hp/repair.sh --execute --queue Office --host 192.0.2.99"
    # That one, and the one below the test page.
    [ "$(printf '%s\n' "$output" | grep -c 'repair.sh --execute')" -eq 2 ]
    [ "$(printf '%s\n' "$output" | grep -c 'repair.sh --execute --queue Office --host 192.0.2.99$')" -eq 2 ]
  done
}
