#!/usr/bin/env bats
#
# lucky.sh decides by itself, so repair.sh must look again before it acts.

load test_helper

setup() {
  setup_mock_printer_env
  set_mock_state status_mode ready
  # Job 11, a normal print, is visible from request number START on.
  printf '1000000\n' > "${MOCK_STATE_DIR}/start"
  : > "${MOCK_STATE_DIR}/requests"
  count_requests
}

# Count every request, and show the new print once it has started.
count_requests() {
  local tool

  for tool in curl ipptool; do
    mv "${MOCK_BIN}/$tool" "${MOCK_BIN}/$tool.mock"
    cat > "${MOCK_BIN}/$tool" <<'MOCK'
#!/usr/bin/env bash
state="$MOCK_PRINTER_STATE_DIR"
request="$*"
echo "${request//$'\n'/ }" >> "$state/requests"
started=0
[ "$(wc -l < "$state/requests")" -lt "$(cat "$state/start")" ] || started=1
case "$started $*" in
  *" -X PUT "*/Jobs/JobList/*) echo "${*: -1}" >> "$state/cancelled"; printf 200 ;;
  1*/Jobs/JobList)
    "$0.mock" "$@" | grep -v '</j:JobList>'
    printf '<j:Job>\n<j:JobUrl>/Jobs/JobList/11</j:JobUrl>\n<j:JobCategory>Print</j:JobCategory>\n<j:JobState>Processing</j:JobState>\n</j:Job>\n</j:JobList>\n'
    ;;
  1*get-printer-attributes.test) "$0.mock" "$@" | sed 's/= idle$/= processing/' ;;
  1*get-jobs.test)
    printf '        status-code = successful-ok (successful-ok)\n'
    printf '        job-id (integer) = 11\n        job-state (enum) = processing\n'
    ;;
  *) exec "$0.mock" "$@" ;;
esac
MOCK
    chmod +x "${MOCK_BIN}/$tool"
  done
  cat > "${MOCK_BIN}/nc" <<'MOCK'
#!/usr/bin/env bash
wc -l < "$MOCK_PRINTER_STATE_DIR/requests" >> "$MOCK_PRINTER_STATE_DIR/resets"
MOCK
  # An address needs no lookup, so nothing here has to wait.
  set_mock_device_uri "ipp://192.0.2.25/ipp/print"
  printf '#!/usr/bin/env bash\n' > "${MOCK_BIN}/sleep"
}

# Run lucky.sh with a print starting at every request in turn. Only requests
# that can show a job matter: a start before any other looks the same.
try_every_start() {
  local start starts last reset

  run "$LUCKY_UNDER_TEST"
  [ -s "${MOCK_STATE_DIR}/resets" ]
  last="$(tail -n 1 "${MOCK_STATE_DIR}/resets")"
  starts="$(grep -nE '/Jobs/JobList$|get-(jobs|printer-attributes).test$' "${MOCK_STATE_DIR}/requests" | cut -d: -f1)"
  # Nothing is asked between the last look at the jobs and a reset.
  for reset in $(cat "${MOCK_STATE_DIR}/resets"); do
    sed -n "${reset}p" "${MOCK_STATE_DIR}/requests" | grep -q 'get-jobs.test$'
  done

  for start in $starts; do
    [ "$start" -le "$last" ] || break
    : > "${MOCK_STATE_DIR}/requests"
    rm -f "${MOCK_STATE_DIR}/resets" "${MOCK_STATE_DIR}/cancelled"
    printf '%s\n' "$start" > "${MOCK_STATE_DIR}/start"
    run "$LUCKY_UNDER_TEST"

    for reset in $(cat "${MOCK_STATE_DIR}/resets" 2>/dev/null); do
      [ "$reset" -lt "$start" ] || { echo "reset after the print started at request $start"; return 1; }
    done
    if grep -q 'JobList/11' "${MOCK_STATE_DIR}/cancelled" 2>/dev/null; then
      echo "print cancelled, started at request $start"
      return 1
    fi
  done
}

@test "a print that starts at any moment of lucky is left alone: old error log" {
  set_mock_state product_logs_mode single-line-error
  try_every_start
}

@test "a print that starts at any moment of lucky is left alone: stuck job that will not cancel" {
  set_mock_state job_list_mode processing
  try_every_start
}

@test "a print that starts after lucky's look holds the repair back with exit 0" {
  set_mock_state product_logs_mode single-line-error
  # The last request of the first look is the ninth.
  printf '10\n' > "${MOCK_STATE_DIR}/start"

  run "$LUCKY_UNDER_TEST"

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "Nothing was repaired: the printer is now active: IPP says a job is printing"
  assert_output_not_contains "$output" "Repair attempted."
  assert_file_not_exists "${MOCK_STATE_DIR}/resets"
  assert_file_not_exists "${MOCK_STATE_DIR}/last_eprint_put_payload.xml"
  [ -f "${MOCK_STATE_DIR}/last_lp_file.ps" ]
}

@test "repair --only-if-stuck repairs the job that was seen" {
  set_mock_state job_list_mode processing

  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --only-if-stuck /Jobs/JobList/10 --plain

  assert_file_contains "${MOCK_STATE_DIR}/cancelled" "/Jobs/JobList/10"
  [ -s "${MOCK_STATE_DIR}/resets" ]
}

@test "repair --only-if-stuck holds back, and exits 1, when another job is stuck" {
  set_mock_state job_list_mode processing

  for seen in none /Jobs/JobList/9 "/Jobs/JobList/9 /Jobs/JobList/10"; do
    run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --only-if-stuck "$seen" --plain

    [ "$status" -eq 1 ]
    assert_output_contains "$output" "not the jobs seen before"
    assert_file_not_exists "${MOCK_STATE_DIR}/resets"
    assert_file_not_exists "${MOCK_STATE_DIR}/cancelled"
  done
}

@test "repair --only-if-stuck holds back, and exits 1, when a job list cannot be read" {
  set_mock_state product_logs_mode single-line-error

  for list in /Jobs/JobList get-jobs.test; do
    for tool in curl ipptool; do
      mv "${MOCK_BIN}/$tool" "${MOCK_BIN}/$tool.real"
      # shellcheck disable=SC2016 # expanded by the stand-in
      printf '#!/usr/bin/env bash\ncase "$*" in *%s) exit 1 ;; esac\nexec "%s" "$@"\n' "$list" "${MOCK_BIN}/$tool.mock" > "${MOCK_BIN}/$tool"
      chmod +x "${MOCK_BIN}/$tool"
    done

    run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --only-if-stuck none --plain

    [ "$status" -eq 1 ]
    assert_output_contains "$output" "NOTE: Nothing was repaired:"
    assert_file_not_exists "${MOCK_STATE_DIR}/resets"
    for tool in curl ipptool; do mv "${MOCK_BIN}/$tool.real" "${MOCK_BIN}/$tool"; done
  done
}

@test "repair --only-if-stuck does nothing, and exits 0, when the printer has recovered" {
  run "$REPAIR_SCRIPT_UNDER_TEST" --host 192.0.2.25 --execute --only-if-stuck /Jobs/JobList/10 --plain

  [ "$status" -eq 0 ]
  assert_output_contains "$output" "Nothing was repaired: the printer is now healthy"
  assert_output_not_contains "$output" "repair_action="
  for step in soft-reset-pjl cancel-connecting experimental-clear-jobs; do
    assert_output_contains "$output" "repair_skipped=$step"
  done
  assert_file_not_exists "${MOCK_STATE_DIR}/resets"
}

@test "diagnostics refuses --only-if-stuck, and repair help explains it and its gap" {
  run "$SCRIPT_UNDER_TEST" --only-if-stuck none
  [ "$status" -eq 2 ]

  run "$REPAIR_SCRIPT_UNDER_TEST" --help
  assert_output_contains "$output" "--only-if-stuck JOBS"
  assert_output_contains "$output" "between the last look and the change"
}

# ---- a look straight before every change ----

# Run SNIPPET first in the stand-in for TOOL; $state is the state directory.
before() {
  mv "${MOCK_BIN}/$1" "${MOCK_BIN}/$1.counted"
  # The counting stand-in runs "$0.mock".
  [ ! -e "${MOCK_BIN}/$1.mock" ] || mv "${MOCK_BIN}/$1.mock" "${MOCK_BIN}/$1.counted.mock"
  # shellcheck disable=SC2016 # expanded by the stand-in
  printf '#!/usr/bin/env bash\nstate="$MOCK_PRINTER_STATE_DIR"\n%s\nexec "$0.counted" "$@"\n' "$2" > "${MOCK_BIN}/$1"
  chmod +x "${MOCK_BIN}/$1"
}

# IPP shows a job printing once the file named $1 exists.
print_job_10_after() {
  before ipptool '[ ! -s "$state/'"$1"'" ] || case "$*" in
  *get-printer-attributes.test) "$0.counted" "$@" | sed "s/= idle$/= processing/"; exit ;;
  *get-jobs.test)
    printf "        status-code = successful-ok (successful-ok)\n"
    printf "        job-id (integer) = 10\n        job-state (enum) = processing\n"
    exit ;;
esac'
}

# Job 10 prints once $1 exists, and must not be cancelled.
assert_freed_job_is_kept() {
  set_mock_state job_list_mode processing
  set_mock_state eprint_mode "$2"
  print_job_10_after "$1"

  run "$LUCKY_UNDER_TEST"

  assert_file_not_exists "${MOCK_STATE_DIR}/cancelled"
  [ "$status" -eq 0 ]
  [ "$(wc -l < "${MOCK_STATE_DIR}/resets")" -eq 1 ]
  assert_output_contains "$output" "Repair step left out: experimental-clear-jobs: the printer is now active: IPP says a job is printing"
}

@test "a job that the reset sets free, and then prints, is not cancelled" {
  assert_freed_job_is_kept resets disabled
}

@test "a job that prints after the web services step is not cancelled" {
  assert_freed_job_is_kept last_eprint_put_payload.xml registered
  [ -s "${MOCK_STATE_DIR}/last_eprint_put_payload.xml" ]
}

@test "a new job that reuses the number of the stuck one is not cancelled" {
  set_mock_state job_list_mode processing
  # The first job list after the reset is the last to show the stuck job 10.
  before curl 'case "$*" in */Jobs/JobList)
  "$0.counted" "$@"
  [ ! -s "$state/resets" ] || echo x > "$state/reused"
  exit ;;
esac'
  print_job_10_after reused

  run "$LUCKY_UNDER_TEST"

  assert_file_not_exists "${MOCK_STATE_DIR}/cancelled"
  [ "$status" -eq 0 ]
}

@test "every change to the printer comes straight after a look at its jobs" {
  # The job will not cancel, so every step runs.
  set_mock_state job_list_mode processing

  run "$LUCKY_UNDER_TEST"

  [ "$status" -eq 1 ]
  [ "$(wc -l < "${MOCK_STATE_DIR}/resets")" -eq 2 ]
  changes="$(grep -n ' -X PUT ' "${MOCK_STATE_DIR}/requests" | cut -d: -f1)"
  # Web services and job 10.
  [ "$(printf '%s\n' "$changes" | wc -l)" -eq 2 ]
  for change in $changes; do
    sed -n "$((change - 1))p" "${MOCK_STATE_DIR}/requests" | grep -q 'get-jobs.test$'
  done
  for reset in $(cat "${MOCK_STATE_DIR}/resets"); do
    sed -n "${reset}p" "${MOCK_STATE_DIR}/requests" | grep -q 'get-jobs.test$'
  done
}

@test "web services are left on when the reset has already cured the printer" {
  set_mock_state job_list_mode processing
  before nc 'echo empty > "$state/job_list_mode"'

  run "$LUCKY_UNDER_TEST"

  [ "$status" -eq 0 ]
  assert_file_not_exists "${MOCK_STATE_DIR}/last_eprint_put_payload.xml"
  assert_output_contains "$output" "Repair step left out: cancel-connecting: the printer is now healthy"
}

@test "lucky clears a truly stuck job and exits 0" {
  set_mock_state job_list_mode processing
  before curl 'case "$*" in
  *" -X PUT "*/Jobs/JobList/*) echo empty > "$state/job_list_mode" ;;
esac'

  run "$LUCKY_UNDER_TEST"

  [ "$status" -eq 0 ]
  assert_file_contains "${MOCK_STATE_DIR}/cancelled" "/Jobs/JobList/10"
  [ "$(wc -l < "${MOCK_STATE_DIR}/resets")" -eq 1 ]
}

@test "lucky says what to do next when the repair is held back" {
  set_mock_state product_logs_mode single-line-error
  printf '10\n' > "${MOCK_STATE_DIR}/start"

  run "$LUCKY_UNDER_TEST"

  assert_output_contains "$output" "Wait for any job to finish, then run the same command again."
  assert_output_contains "$output" "If a job stays stuck, run this, which ends every print job: ./hp/repair.sh --execute --queue HP_Test_Series__ABC123_ --host 192.0.2.25"
}

@test "a job list that gives no answer is never healthy" {
  set_mock_state job_list_mode processing
  # Fail read number FAIL of the job list.
  before curl 'case "$*" in *" -X PUT "*) ;; */Jobs/JobList)
  echo x >> "$state/list_reads"
  [ "$(wc -l < "$state/list_reads")" -ne "$(cat "$state/fail")" ] || exit 28 ;;
esac'

  # Both reads of the first look; then, after the reading before the repair,
  # both reads of the look before the reset.
  for fail in 1 2 4 5; do
    printf '%s\n' "$fail" > "${MOCK_STATE_DIR}/fail"
    : > "${MOCK_STATE_DIR}/list_reads"
    run "$LUCKY_UNDER_TEST"

    assert_output_contains "$output" "could not read the printer's job list"
    assert_output_not_contains "$output" "Everything looks OK"
    assert_output_not_contains "$output" "now healthy"
    assert_file_not_exists "${MOCK_STATE_DIR}/resets"
    [ "$fail" -lt 3 ] || [ "$status" -eq 1 ]
  done
}

# ---- several stuck jobs ----

# HP lists jobs 10 and 12 as processing, without those in the "ended" file.
# Cancelling a job ends it.
serve_two_stuck_jobs() {
  # shellcheck disable=SC2016 # expanded by the stand-in
  before curl 'case "$*" in
  *" -X PUT "*/Jobs/JobList/*) echo "${*: -1}" | sed "s/.*JobList.//" >> "$state/ended" ;;
  */Jobs/JobList)
    echo "$*" >> "$state/requests"
    printf "<j:JobList>\n"
    for job in 10 12; do
      ! grep -qx "$job" "$state/ended" 2>/dev/null || continue
      printf "<j:Job>\n<j:JobUrl>/Jobs/JobList/$job</j:JobUrl>\n<j:JobCategory>Print</j:JobCategory>\n<j:JobState>Processing</j:JobState>\n</j:Job>\n"
    done
    printf "</j:JobList>\n"
    exit ;;
esac'
}

@test "a second job that prints once the first is cancelled is not cancelled" {
  serve_two_stuck_jobs
  print_job_10_after ended

  run "$LUCKY_UNDER_TEST"

  [ "$(wc -l < "${MOCK_STATE_DIR}/cancelled")" -eq 1 ]
  assert_file_contains "${MOCK_STATE_DIR}/cancelled" "/Jobs/JobList/10"
  [ "$status" -eq 0 ]
  assert_output_contains "$output" "Repair step left out: experimental-clear-jobs: stopped after asking to cancel /Jobs/JobList/10: the printer is now active: IPP says a job is printing"
  assert_output_not_contains "$output" "a job is still processing"
}

@test "two truly stuck jobs are both cancelled, each straight after a look" {
  serve_two_stuck_jobs

  run "$LUCKY_UNDER_TEST"

  [ "$status" -eq 0 ]
  [ "$(wc -l < "${MOCK_STATE_DIR}/cancelled")" -eq 2 ]
  for change in $(grep -n ' -X PUT .*/Jobs/JobList/' "${MOCK_STATE_DIR}/requests" | cut -d: -f1); do
    sed -n "$((change - 1))p" "${MOCK_STATE_DIR}/requests" | grep -q 'get-jobs.test$'
  done
}
