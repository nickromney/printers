#!/usr/bin/env bats
#
# Health-state decision tests
#
# These test the interpretation logic that maps raw printer signals to the
# print_engine_health, cloud_health, and mac_queue_health values emitted
# by --plain output. This is the "deep" logic in the codebase — the only
# place that turns collected data into a human-meaningful verdict.
#
# Tests use --plain mode and the --host flag to bypass DNS-SD lookup,
# confirming each health state via the machine-readable summary.

load test_helper

setup() {
  setup_mock_printer_env
}

# ---- print_engine_health ----

@test "print_engine_health is healthy when printer is ready and logs are clean" {
  printf 'ready\n'  > "${MOCK_STATE_DIR}/status_mode"
  printf 'clean\n'  > "${MOCK_STATE_DIR}/product_logs_mode"
  printf 'completed\n' > "${MOCK_STATE_DIR}/job_list_mode"

  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "print_engine_health=healthy"
}

@test "print_engine_health is degraded when HP error log is non-empty" {
  printf 'ready\n'           > "${MOCK_STATE_DIR}/status_mode"
  printf 'single-line-error\n' > "${MOCK_STATE_DIR}/product_logs_mode"
  printf 'completed\n'      > "${MOCK_STATE_DIR}/job_list_mode"

  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "print_engine_health=degraded"
}

@test "print_engine_health is active when status is not ready" {
  # status_mode=warning gives StatusCategory=subscribedPagesLow (not ready)
  printf 'warning\n' > "${MOCK_STATE_DIR}/status_mode"
  printf 'clean\n'   > "${MOCK_STATE_DIR}/product_logs_mode"
  printf 'completed\n' > "${MOCK_STATE_DIR}/job_list_mode"

  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "print_engine_health=active"
}

@test "print_engine_health is stuck when HP has processing job but IPP reports idle" {
  # HP job list has a Processing job; IPP mock always returns idle/no jobs
  printf 'processing\n' > "${MOCK_STATE_DIR}/job_list_mode"
  printf 'warning\n'    > "${MOCK_STATE_DIR}/status_mode"

  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "print_engine_health=stuck"
}

# ---- cloud_health ----

@test "unavailable device status is unknown rather than a healthy engine" {
  for tool in curl ipptool snmpget snmpwalk; do
    cat > "${MOCK_BIN}/$tool" <<'EOF'
#!/usr/bin/env bash
echo "fixture transport unavailable" >&2
exit 7
EOF
    chmod +x "${MOCK_BIN}/$tool"
  done

  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "print_engine_health=unknown"
  assert_output_contains "$output" "status_category=unknown"
  assert_output_contains "$output" "cloud_health=unknown"
  assert_output_contains "$output" "mac_queue_health=healthy"
}

@test "cloud_health is disabled when all ePrint services are off and unregistered" {
  printf 'disabled\n' > "${MOCK_STATE_DIR}/eprint_mode"
  printf 'ready\n'    > "${MOCK_STATE_DIR}/status_mode"

  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "cloud_health=disabled"
  assert_output_contains "$output" "eprint_registration_state=unregistered"
}

@test "cloud_health is degraded when subscription cartridges are installed but cloud not connected" {
  # eprint_mode=registered gives: registered + connected XMPP + disconnected signaling
  printf 'registered\n' > "${MOCK_STATE_DIR}/eprint_mode"
  # Consumable mock has 2 subscription cartridges
  # Signaling is disconnected → cloud_health=degraded

  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "cloud_health=degraded"
}

# ---- mac_queue_health ----

@test "mac_queue_health is healthy when queue is enabled and idle" {
  # Default mock: lpstat reports "is idle, enabled"
  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "mac_queue_health=healthy"
}

@test "mac_queue_health is degraded when CUPS queue is disabled" {
  # Override mock lpstat to report a disabled queue
  cat > "${MOCK_BIN}/lpstat" <<'EOF'
#!/usr/bin/env bash
queue="HP_Test_Series__ABC123_"
case "$*" in
  "-d")   printf 'system default destination: %s\n' "$queue" ;;
  "-p")   printf 'printer %s disabled since Sun Mar 22 21:17:15 2026 -\n\t(reason: paused)\n' "$queue" ;;
  "-p -d -v")
    printf 'printer %s disabled since Sun Mar 22 21:17:15 2026 -\n\t(reason: paused)\n' "$queue"
    printf 'system default destination: %s\n' "$queue"
    printf 'device for %s: dnssd://HP%%20Test%%20Series%%20%%5BABC123%%5D._ipp._tcp.local./?uuid=11111111-2222-3333-4444-555555555555\n' "$queue"
    ;;
  "-l -p HP_Test_Series__ABC123_")
    printf 'printer %s disabled since Sun Mar 22 21:17:15 2026 -\n\t(reason: paused)\n\tDescription: HP Test Series [ABC123]\n' "$queue" ;;
  "-W all -o HP_Test_Series__ABC123_"|"-W not-completed -o HP_Test_Series__ABC123_")
    exit 0 ;;
  *)
    printf 'unexpected lpstat args: %s\n' "$*" >&2; exit 1 ;;
esac
EOF
  chmod +x "${MOCK_BIN}/lpstat"

  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "mac_queue_health=degraded"
}

@test "plain print_engine_health is stuck when IPP reports a full spool" {
  set_mock_state status_mode ready
  set_mock_state ipp_mode spool-full-no-jobs

  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "print_engine_health=stuck"
}

@test "plain print_engine_health is unknown when only IPP status can be read" {
  printf '#!/usr/bin/env bash\nexit 7\n' > "${MOCK_BIN}/curl"

  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "print_engine_health=unknown"
  assert_output_contains "$output" "print_engine_detail=could not read the printer's job list"
  assert_output_contains "$output" "status_category=unknown"
}

# The job list request gets HTTP code $1 and the body $2.
print_engine_health_without_job_list() {
  [ -e "${MOCK_BIN}/curl.mock" ] || mv "${MOCK_BIN}/curl" "${MOCK_BIN}/curl.mock"
  printf '#!/usr/bin/env bash\ncase "$*" in *http_code*/Jobs/JobList) printf %s ;; */Jobs/JobList) printf "%s" ;; *) exec "$0.mock" "$@" ;; esac\n' "$1" "$2" > "${MOCK_BIN}/curl"
  chmod +x "${MOCK_BIN}/curl"
  "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain | sed -n 's/^print_engine_health=//p'
}

@test "a printer without a job list page can still be healthy" {
  set_mock_state status_mode ready

  for body in "" "<html><title>Not Found</title></html>"; do
    [ "$(print_engine_health_without_job_list 404 "$body")" = "healthy" ]
    [ "$(print_engine_health_without_job_list 302 "$body")" = "healthy" ]
  done
}

@test "a job list that could not be read is unknown, with or without an error page" {
  set_mock_state status_mode ready

  # After a 200 the page exists, so the first request timed out.
  for code in 503 000 200; do
    [ "$(print_engine_health_without_job_list "$code" "")" = "unknown" ]
  done
  [ "$(print_engine_health_without_job_list 503 "<html><title>Service Unavailable</title></html>")" = "unknown" ]
}

# ---- a job in progress is not a stuck job ----

# Serve get-jobs from FILE, and everything else from the usual stand-in.
set_mock_ipp_jobs() {
  mv "${MOCK_BIN}/ipptool" "${MOCK_BIN}/ipptool.mock"
  cat > "${MOCK_BIN}/ipptool" <<MOCK
#!/usr/bin/env bash
case "\$*" in *get-jobs.test) cat "$1" ;; *) exec "\$0.mock" "\$@" ;; esac
MOCK
  chmod +x "${MOCK_BIN}/ipptool"
}

# The layout ipptool -tv prints: the request, then groups split by separators.
write_ipp_jobs() {
  cat > "${MOCK_STATE_DIR}/ipp-jobs.txt" <<'OUT'
"/usr/share/cups/ipptool/get-jobs.test":
    Get-Jobs:
        attributes-charset (charset) = utf-8
        attributes-natural-language (naturalLanguage) = en
        printer-uri (uri) = ipp://192.0.2.25/ipp/print
        requested-attributes (1setOf keyword) = job-id,job-uri,job-state,job-state-reasons,job-name,job-impressions
    Get pending jobs                                                     [PASS]
        RECEIVED: 412 bytes in response
        status-code = successful-ok (successful-ok)
        attributes-charset (charset) = utf-8
        attributes-natural-language (naturalLanguage) = en
        -- separator --
        job-impressions (integer) = 3
        job-impressions-completed (integer) = 1
        job-id (integer) = 42
        job-state (enum) = processing
        job-state-reasons (keyword) = job-printing
        job-name (nameWithoutLanguage) = a = b.pdf
        -- separator --
        job-id (integer) = 43
        job-state (enum) = pending
        job-state-reasons (keyword) = none
        job-name (nameWithoutLanguage) = second.pdf
OUT
}

@test "every IPP job is read, in any attribute order and without impression counts" {
  write_ipp_jobs
  set_mock_ipp_jobs "${MOCK_STATE_DIR}/ipp-jobs.txt"

  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "IPP jobs:
job-id=42 job-name=a = b.pdf job-state=processing reasons=job-printing impressions=1/3
job-id=43 job-name=second.pdf job-state=pending reasons=none impressions=unknown/unknown
"
}

@test "a job that IPP shows printing is not stuck, even without impression counts" {
  write_ipp_jobs
  sed -i.bak '/job-impressions.*(integer)/d' "${MOCK_STATE_DIR}/ipp-jobs.txt"
  set_mock_ipp_jobs "${MOCK_STATE_DIR}/ipp-jobs.txt"
  set_mock_state job_list_mode processing
  set_mock_state status_mode ready

  run "$LUCKY_UNDER_TEST"

  [ "$status" -eq 0 ]
  assert_output_not_contains "$output" "Found a problem"
  assert_file_not_exists "${MOCK_STATE_DIR}/last_nc_args.txt"
}

@test "a processing job is not called stuck unless IPP says the printer is idle" {
  set_mock_state job_list_mode processing
  set_mock_state ipp_state processing
  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain
  assert_output_not_contains "$output" "print_engine_health=stuck"

  printf '#!/usr/bin/env bash\necho "ipptool: Unable to connect" >&2\nexit 1\n' > "${MOCK_BIN}/ipptool"
  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain
  assert_output_not_contains "$output" "print_engine_health=stuck"
}

@test "a copy being made at the printer is not a stuck print job" {
  set_mock_state job_list_mode processing
  sed -i.bak 's#<j:JobCategory>Print<#<j:JobCategory>Copy<#' "${MOCK_BIN}/curl"

  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain

  assert_output_not_contains "$output" "print_engine_health=stuck"
}

@test "a full spool is stuck when it is one of several reasons" {
  set_mock_state status_mode ready
  set_mock_state ipp_mode spool-full-no-jobs
  sed -i.bak 's/reasons="spool-area-full-report"/reasons="media-low-warning,spool-area-full-report"/' "${MOCK_BIN}/ipptool"

  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain

  assert_output_contains "$output" "print_engine_health=stuck"
}

@test "mac_queue_health is unknown for a queue CUPS does not know" {
  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --queue Typo --plain

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "mac_queue_health=unknown"
}

@test "an enabled queue with disabled in its name is healthy" {
  sed -i.bak 's/HP_Test_Series__ABC123_/HP_disabled_access/g' "${MOCK_BIN}/lpstat"

  run "$SCRIPT_UNDER_TEST" --host 192.0.2.25 --plain

  assert_output_contains "$output" "mac_queue_health=healthy"
}
