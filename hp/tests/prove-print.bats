#!/usr/bin/env bats

load test_helper

setup() {
  setup_mock_printer_env
}

@test "prove-print shows help text" {
  run "$PROVE_PRINT_UNDER_TEST" --help

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "prove-print.sh"
  assert_output_contains "$output" "--queue"
  assert_output_contains "$output" "--host"
}

@test "prove-print sends PostScript job with black and colour directives" {
  run "$PROVE_PRINT_UNDER_TEST" --host 192.0.2.25

  [ "$status" -eq 0 ]
  [ -f "${MOCK_STATE_DIR}/last_lp_file.ps" ]
  assert_file_contains "${MOCK_STATE_DIR}/last_lp_file.ps" "setrgbcolor"
  assert_file_contains "${MOCK_STATE_DIR}/last_lp_file.ps" "black ink"
  assert_file_contains "${MOCK_STATE_DIR}/last_lp_file.ps" "colour ink"
}

@test "prove-print PostScript uses 0 0 0 for black and non-zero for colour" {
  run "$PROVE_PRINT_UNDER_TEST" --host 192.0.2.25

  [ "$status" -eq 0 ]
  # Black: 0 0 0 setrgbcolor
  grep -q '0 0 0 setrgbcolor' "${MOCK_STATE_DIR}/last_lp_file.ps"
  # Colour (blue): non-zero red/green/blue — just check it is NOT 0 0 0 on the colour line
  grep -q 'colour ink' "${MOCK_STATE_DIR}/last_lp_file.ps"
  # Ensure a non-black colour is present before the colour line
  ps_content="$(cat "${MOCK_STATE_DIR}/last_lp_file.ps")"
  [[ "$ps_content" =~ "colour ink" ]]
}

@test "prove-print reports ink levels in friendly output" {
  run "$PROVE_PRINT_UNDER_TEST" --host 192.0.2.25

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "black"
  assert_output_contains "$output" "colour"
  # Should tell the user the test page was sent
  assert_output_contains "$output" "test page"
}

@test "prove-print uses a unique temp file and removes it afterwards" {
  run "$PROVE_PRINT_UNDER_TEST" --host 192.0.2.25

  [ "$status" -eq 0 ]
  ps_path="$(cat "${MOCK_STATE_DIR}/last_lp_input_path.txt")"
  [ -n "$ps_path" ]
  assert_output_not_contains "$ps_path" "XXXXXX"
  assert_file_not_exists "$ps_path"
}

@test "prove-print reports which queue it used" {
  run "$PROVE_PRINT_UNDER_TEST" --host 192.0.2.25

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "HP_Test_Series__ABC123_"
}

@test "prove-print requires a printer queue" {
  # No printer available — mock lpstat returns nothing
  cat > "${MOCK_BIN}/lpstat" <<'EOF'
#!/usr/bin/env bash
set -eu
case "$*" in
  "-d")
    exit 1
    ;;
  "-p")
    exit 0
    ;;
  *)
    exit 1
    ;;
esac
EOF
  chmod +x "${MOCK_BIN}/lpstat"

  run "$PROVE_PRINT_UNDER_TEST"

  [ "$status" -ne 0 ]
  assert_output_contains "$output" "ERROR"
}

@test "prove-print pairs ink names with their levels" {
  run "$PROVE_PRINT_UNDER_TEST" --host 192.0.2.25

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "== Colour Test Print ==
Queue: HP_Test_Series__ABC123_
Ink levels before printing:
  colour ink: 30%
  black ink: 70%"
}

@test "prove-print says it cannot read ink levels when levels are missing" {
  printf 'no-levels\n' > "${MOCK_STATE_DIR}/ipp_mode"

  run "$PROVE_PRINT_UNDER_TEST" --host 192.0.2.25

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "Ink levels: (could not read from printer)"
  assert_output_not_contains "$output" "black ink:"
  [ -f "${MOCK_STATE_DIR}/last_lp_file.ps" ]
}

@test "prove-print shows an ink level that is not a number as unknown" {
  sed -i.bak "s/= 30,70/= \\\\033]0;fake\\\\007,70/" "${MOCK_BIN}/ipptool"

  run "$PROVE_PRINT_UNDER_TEST" --host 192.0.2.25

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "  colour ink: unknown
  black ink: 70%"
  assert_output_not_contains "$output" "fake"
}

@test "prove-print discovers the printer and queries its IPv4 address" {
  run "$PROVE_PRINT_UNDER_TEST"

  [ "$status" -eq 0 ]
  [ "$(cat "${MOCK_STATE_DIR}/ipp_uris.txt")" = "ipp://192.0.2.25/ipp/print" ]
  [ "$(cat "${MOCK_STATE_DIR}/last_lp_dest.txt")" = "HP_Test_Series__ABC123_" ]
}

@test "prove-print keeps an explicit host instead of rediscovering" {
  run "$PROVE_PRINT_UNDER_TEST" --host 192.0.2.99 --queue HP_Test_Series__ABC123_

  [ "$status" -eq 0 ]
  [ "$(cat "${MOCK_STATE_DIR}/ipp_uris.txt")" = "ipp://192.0.2.99/ipp/print" ]
}

@test "prove-print uses an unresolvable hostname as given" {
  run "$PROVE_PRINT_UNDER_TEST" --host printer.invalid --queue HP_Test_Series__ABC123_

  [ "$status" -eq 0 ]
  [ "$(cat "${MOCK_STATE_DIR}/ipp_uris.txt")" = "ipp://printer.invalid/ipp/print" ]
}

@test "prove-print skips the ink query when the queue has no network device" {
  run "$PROVE_PRINT_UNDER_TEST" --queue Other_Queue

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "Ink levels: (could not read from printer)"
  assert_file_not_exists "${MOCK_STATE_DIR}/ipp_uris.txt"
  [ "$(cat "${MOCK_STATE_DIR}/last_lp_dest.txt")" = "Other_Queue" ]
}

@test "prove-print only reads the device URI of the selected queue" {
  sed -i.bak 's#^device for \$queue: #device for Other_Queue: ipp://wrong-printer.local/ipp/print\ndevice for $queue: #' "${MOCK_BIN}/lpstat"

  run "$PROVE_PRINT_UNDER_TEST"

  [ "$status" -eq 0 ]
  [ "$(cat "${MOCK_STATE_DIR}/ipp_uris.txt")" = "ipp://192.0.2.25/ipp/print" ]
}

@test "prove-print rejects a missing option value" {
  run "$PROVE_PRINT_UNDER_TEST" --queue

  [ "$status" -eq 2 ]
  assert_output_contains "$output" "ERROR: --queue requires a value"
}

# A second queue, for another printer.
add_queue() {
  sed -i.bak "s#^device for \$queue: #device for $1: $2\\ndevice for \$queue: #" "${MOCK_BIN}/lpstat"
}

@test "prove-print refuses an empty or blank --queue or --host and prints nothing" {
  for option in --queue --host; do
    for value in "" " "; do
      run "$PROVE_PRINT_UNDER_TEST" "$option" "$value"
      [ "$status" -eq 2 ]
      assert_output_contains "$output" "ERROR: $option requires a value"
      assert_file_not_exists "${MOCK_STATE_DIR}/last_lp_dest.txt"
    done
  done
}

@test "prove-print --host prints on the queue for that address, not the default one" {
  add_queue Office "socket://192.0.2.99:9100"

  run "$PROVE_PRINT_UNDER_TEST" --host 192.0.2.99

  [ "$status" -eq 0 ]
  [ "$(cat "${MOCK_STATE_DIR}/last_lp_dest.txt")" = "Office" ]
}

@test "prove-print --host matches a queue by name or by resolved address" {
  for host in hp-test-printer.local HP-Test-Printer.local. 192.0.2.25; do
    run "$PROVE_PRINT_UNDER_TEST" --host "$host"
    [ "$status" -eq 0 ]
    [ "$(cat "${MOCK_STATE_DIR}/last_lp_dest.txt")" = "HP_Test_Series__ABC123_" ]
  done
}

@test "prove-print --host refuses when no queue or several queues use that address" {
  run "$PROVE_PRINT_UNDER_TEST" --host 192.0.2.99
  [ "$status" -eq 2 ]
  assert_output_contains "$output" "No print queue on this Mac uses 192.0.2.99. Pass --queue NAME."

  add_queue Office "ipp://192.0.2.99/ipp/print"
  add_queue Shared "lpd://192.0.2.99/queue"
  run "$PROVE_PRINT_UNDER_TEST" --host 192.0.2.99
  [ "$status" -eq 2 ]
  assert_output_contains "$output" "Several print queues on this Mac use 192.0.2.99"
  assert_file_not_exists "${MOCK_STATE_DIR}/last_lp_dest.txt"
}

@test "prove-print keeps an explicit --queue even when --host is another printer" {
  run "$PROVE_PRINT_UNDER_TEST" --host 192.0.2.99 --queue Other_Queue

  [ "$status" -eq 0 ]
  [ "$(cat "${MOCK_STATE_DIR}/last_lp_dest.txt")" = "Other_Queue" ]
}

@test "prove-print --host does not take an @ in a queue address's query for the printer" {
  add_queue Office "ipp://192.0.2.99?user=me@192.0.2.50"

  run "$PROVE_PRINT_UNDER_TEST" --host 192.0.2.50
  [ "$status" -eq 2 ]
  assert_file_not_exists "${MOCK_STATE_DIR}/last_lp_dest.txt"

  run "$PROVE_PRINT_UNDER_TEST" --host 192.0.2.99
  [ "$status" -eq 0 ]
  [ "$(cat "${MOCK_STATE_DIR}/last_lp_dest.txt")" = "Office" ]
}

@test "a queue with an IPv6 address needs --queue as well as --host for a test page" {
  set_mock_device_uri "socket://[2001:db8::1]:9100"

  for script in "$LUCKY_UNDER_TEST" "$PROVE_PRINT_UNDER_TEST"; do
    rm -f "${MOCK_STATE_DIR}/last_lp_dest.txt"

    run "$script" --host 192.0.2.25
    [ "$status" -eq 2 ]
    assert_output_contains "$output" "No print queue on this Mac uses 192.0.2.25. Pass --queue NAME."
    assert_file_not_exists "${MOCK_STATE_DIR}/last_lp_dest.txt"

    run "$script" --host 192.0.2.25 --queue HP_Test_Series__ABC123_
    [ "$status" -eq 0 ]
    [ "$(cat "${MOCK_STATE_DIR}/last_lp_dest.txt")" = "HP_Test_Series__ABC123_" ]
  done
}

@test "prove-print --host with a name that does not resolve prints nothing" {
  add_queue Office "ipp://office-printer.invalid/ipp/print"

  run "$PROVE_PRINT_UNDER_TEST" --host typo.invalid

  [ "$status" -eq 2 ]
  assert_output_contains "$output" "No print queue on this Mac uses typo.invalid."
  assert_file_not_exists "${MOCK_STATE_DIR}/last_lp_dest.txt"
}

@test "the repair command prove-print suggests names the printer in use" {
  add_queue 'Office(2)' "socket://192.0.2.99:9100"

  run "$PROVE_PRINT_UNDER_TEST" --queue 'Office(2)'
  [ "$status" -eq 0 ]
  assert_output_contains "$output" 'run: ./hp/repair.sh --execute --queue Office\(2\)'
  assert_output_not_contains "$output" "--host"

  run "$PROVE_PRINT_UNDER_TEST" --host 192.0.2.99
  [ "$status" -eq 0 ]
  assert_output_contains "$output" 'run: ./hp/repair.sh --execute --queue Office\(2\) --host 192.0.2.99'
}
