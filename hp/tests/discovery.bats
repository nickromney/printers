#!/usr/bin/env bats
#
# Which queue and which printer the scripts pick.

load test_helper

setup() {
  setup_mock_printer_env
}

# Two queues and no default, as lpstat reports it.
remove_default_queue() {
  mv "${MOCK_BIN}/lpstat" "${MOCK_BIN}/lpstat.mock"
  cat > "${MOCK_BIN}/lpstat" <<'MOCK'
#!/usr/bin/env bash
case "$*" in
  -d) echo "no system default destination" ;;
  -p)
    echo "printer Brother_Office is idle.  enabled since Sun Mar 22 21:17:15 2026"
    exec "$0.mock" -p
    ;;
  *) exec "$0.mock" "$@" ;;
esac
MOCK
  chmod +x "${MOCK_BIN}/lpstat"
}

@test "with several queues and no default, nothing is repaired or printed" {
  remove_default_queue

  for script in "$REPAIR_SCRIPT_UNDER_TEST --execute" "$LUCKY_UNDER_TEST" "$PROVE_PRINT_UNDER_TEST"; do
    # shellcheck disable=SC2086 # script plus its option
    run $script

    [ "$status" -eq 2 ]
    assert_output_contains "$output" "several print queues and no default: Brother_Office HP_Test_Series__ABC123_. Pass --queue NAME."
    assert_file_not_exists "${MOCK_STATE_DIR}/last_nc_args.txt"
    assert_file_not_exists "${MOCK_STATE_DIR}/last_lp_dest.txt"
  done
}

@test "a single queue is used when there is no default" {
  sed -i.bak "s/'system default destination: %s.n' .*/'no system default destination\\\\n'/" "${MOCK_BIN}/lpstat"
  [ "$("${MOCK_BIN}/lpstat" -d)" = "no system default destination" ]

  run "$PROVE_PRINT_UNDER_TEST"

  [ "$status" -eq 0 ]
  [ "$(cat "${MOCK_STATE_DIR}/last_lp_dest.txt")" = "HP_Test_Series__ABC123_" ]
}

@test "the printer behind a secure AirPrint queue is found" {
  cat > "${MOCK_BIN}/dns-sd" <<'MOCK'
#!/usr/bin/env bash
case "$*" in
  "-L HP Smart Tank 7300+ [ABC123] _ipps._tcp local.")
    printf '21:18:29.100  HP\\032Smart\\032Tank\\0327300+\\032[ABC123]._ipps._tcp.local. can be reached at hp-test-printer.local.:631 (interface 11)\n' ;;
  "-G v4v6 hp-test-printer.local")
    printf '21:18:29.101  Add  40000002      11  hp-test-printer.local.                 192.0.2.25                                   120\n' ;;
esac
MOCK

  for scheme in dnssd ipps; do
    set_mock_device_uri "${scheme}://HP%20Smart%20Tank%207300+%20%5BABC123%5D._ipps._tcp.local./?uuid=11111111-2222-3333-4444-555555555555"
    run "$SCRIPT_UNDER_TEST" --plain
    [ "$status" -eq 0 ]
    assert_output_contains "$output" "ipv4=192.0.2.25"
    mv "${MOCK_BIN}/lpstat.bak" "${MOCK_BIN}/lpstat"
  done
}

@test "an interrupted lookup leaves no process and no temp file behind" {
  cat > "${MOCK_BIN}/dns-sd" <<'MOCK'
#!/usr/bin/env bash
echo "$$" > "${MOCK_PRINTER_STATE_DIR}/dns_sd_pid"
exec perl -e 'alarm 20; sleep 30'
MOCK
  # Ctrl-C reaches the whole process group; it comes while the lookup waits.
  cat > "${MOCK_BIN}/sleep" <<'MOCK'
#!/usr/bin/env bash
until [ -s "${MOCK_PRINTER_STATE_DIR}/dns_sd_pid" ]; do /bin/sleep 0.05; done
kill -s INT 0
MOCK
  mkdir "${TEST_ROOT}/tmp"

  for script in "$SCRIPT_UNDER_TEST" "$PROVE_PRINT_UNDER_TEST" "$LUCKY_UNDER_TEST"; do
    rm -f "${MOCK_STATE_DIR}/dns_sd_pid"
    TMPDIR="${TEST_ROOT}/tmp" run perl -e 'setpgrp; $SIG{INT} = "DEFAULT"; exec @ARGV' "$script"

    [ "$status" -eq 130 ]
    /bin/sleep 0.3
    run kill -0 "$(cat "${MOCK_STATE_DIR}/dns_sd_pid")"
    [ "$status" -ne 0 ]
    [ -z "$(ls "${TEST_ROOT}/tmp")" ]
  done
}

@test "recent jobs are listed on a Mac set to British dates" {
  mv "${MOCK_BIN}/lpstat" "${MOCK_BIN}/lpstat.mock"
  cat > "${MOCK_BIN}/lpstat" <<'MOCK'
#!/usr/bin/env bash
# lpstat prints job times with strftime %c, so they follow the locale.
if [ "$1 ${2:-}" = "-W all" ]; then
  form='%a %d %b %H:%M:%S %Y'
  [ "${LC_ALL:-}" != "C" ] || form='%a %b %e %H:%M:%S %Y'
  printf 'HP_Test_Series__ABC123_-12 nick            10240   %s\n' "$(date "+$form")"
else
  exec "$0.mock" "$@"
fi
MOCK
  chmod +x "${MOCK_BIN}/lpstat"

  LC_ALL=en_GB.UTF-8 run "$SCRIPT_UNDER_TEST" --host 192.0.2.25

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "Recent jobs (last 24 hours):
HP_Test_Series__ABC123_-12 nick"
}
