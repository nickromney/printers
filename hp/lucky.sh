#!/usr/bin/env bash
# lucky.sh — "I'm feeling lucky"
#
# Auto-diagnoses your printer, fixes problems if found, then proves printing works
# by sending a colour test page. No flags required — just run it.
#
# Usage:
#   ./hp/lucky.sh
#   ./hp/lucky.sh --host 192.168.1.42
#
# What it does:
#   1. Finds your printer automatically (or uses --host if given)
#   2. Checks if anything looks wrong
#   3. Tries to fix it if so (clears stuck jobs, resets cloud connection,
#      re-enables a disabled Mac queue, unless --host is given)
#   4. Sends a test page with black and colour ink to prove the printer works

set -u
set -o pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=SCRIPTDIR/lib/printer-discovery.sh
. "$script_dir/lib/printer-discovery.sh"

EXPLICIT_HOST=""
EXPLICIT_QUEUE=""
TIMEOUT_SECONDS=4

usage() {
  cat <<'EOF'
Usage: ./hp/lucky.sh [--queue NAME] [--host HOST]

Auto-diagnoses your printer, runs repair if needed, then proves printing works.
No flags are required — just run it.

Options:
  --queue NAME  CUPS queue to use (the default queue if not given).
  --host HOST   Printer hostname or IP (detected automatically if not given).
                Without --queue, uses the one queue that prints to HOST;
                if there is not exactly one, stops and changes nothing.
  -h, --help    Show this help text.
EOF
}

parse_args() {
  local parse_error=""

  while [ "$#" -gt 0 ]; do
    case "$1" in
      --host|--queue)
        # A blank --host would count as none and allow the queue to be re-enabled.
        ! is_blank "${2:-}" || parse_error="$1 requires a value"
        set_option "$1" "${2:-}"
        shift
        [ "$#" -eq 0 ] || shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        parse_error="Unknown option: $1"
        shift
        ;;
    esac
  done

  if [ -n "$parse_error" ]; then
    printf 'ERROR: %s\n' "$parse_error" >&2
    exit 2
  fi
}

set_option() {
  case "$1" in
    --host) EXPLICIT_HOST="$2" ;;
    --queue) EXPLICIT_QUEUE="$2" ;;
  esac
}

# With --host, the default queue may belong to another printer, so pick by address.
choose_queue() {
  if [ -n "$EXPLICIT_QUEUE" ] || [ -z "$EXPLICIT_HOST" ]; then
    printf '%s' "$EXPLICIT_QUEUE"
  else
    queue_for_host "$EXPLICIT_HOST" "$TIMEOUT_SECONDS"
  fi
}

# Read KEY from diagnostics --plain output.
plain_field() {
  printf '%s\n' "$1" | sed -n "s/^$2=//p"
}

# "stuck"    — job is trapped in the print engine (most common cause of "it just stopped")
# "degraded" — the printer has logged internal errors
# A disabled Mac queue alone is no reason to reset the printer.
needs_repair() {
  case "$1" in
    stuck|degraded) return 0 ;;
  esac
  return 1
}

# Prints what to do with the Mac queue: nothing, enable or leave.
# With --host, the queue is still this Mac's default one and may print elsewhere.
# A matching address is no proof: one print server can share several printers.
plan_mac_queue() {
  if [ "$1" != "degraded" ]; then
    printf 'nothing'
  elif [ -z "$EXPLICIT_HOST" ]; then
    printf 'enable'
  else
    printf 'leave'
  fi
}

apply_mac_queue_plan() {
  case "$1" in
    enable) enable_mac_queue "$2" ;;
    leave)
      printf '  The print queue %s is disabled. It was left alone because it may belong to another printer.\n' "$2"
      printf '  If it is the right one, run: sudo cupsenable %s\n' "$2"
      ;;
  esac
}

enable_mac_queue() {
  # Output stays visible: cupsenable may ask for a password.
  if cupsenable "$1"; then
    printf '  Re-enabled the print queue.\n'
  else
    printf '  Could not re-enable the print queue, so the test page may not print.\n'
    printf '  Try: sudo cupsenable %s\n' "$1"
  fi
}

main() {
  local diag_output queue host_ip print_engine_health mac_queue_health mac_queue_plan
  local host_args=() queue_args=()

  parse_args "$@"
  [ -z "$EXPLICIT_HOST" ] || host_args=(--host "$EXPLICIT_HOST")

  queue="$(choose_queue)" || exit $?
  [ -z "$queue" ] || queue_args=(--queue "$queue")

  printf '\nChecking your printer...\n'

  diag_output="$("$script_dir/diagnostics.sh" --plain ${queue_args[@]+"${queue_args[@]}"} ${host_args[@]+"${host_args[@]}"} 2>/dev/null)" || {
    printf 'ERROR: Could not find your printer. Is it turned on and connected to the network?\n' >&2
    exit 1
  }

  queue="$(plain_field "$diag_output" queue)"
  # Pin repair and the test page to the queue that was checked.
  [ -z "$queue" ] || queue_args=(--queue "$queue")
  host_ip="$(plain_field "$diag_output" ipv4)"
  print_engine_health="$(plain_field "$diag_output" print_engine_health)"
  mac_queue_health="$(plain_field "$diag_output" mac_queue_health)"

  printf '  Found: %s\n' "${queue:-unknown}"
  if [ "${host_ip:-unknown}" != "unknown" ]; then
    printf '  Network address: %s\n' "$host_ip"
    # Pin later calls to the address diagnostics resolved, unless --host was given.
    [ -n "$EXPLICIT_HOST" ] || host_args=(--host "$host_ip")
  fi

  mac_queue_plan="$(plan_mac_queue "$mac_queue_health")"

  if needs_repair "$print_engine_health"; then
    printf '\n  Found a problem with the printer (%s). Trying to fix it...\n' "$print_engine_health"
    # --plain suppresses technical prose while still running all repair actions.
    "$script_dir/repair.sh" --execute --plain ${queue_args[@]+"${queue_args[@]}"} ${host_args[@]+"${host_args[@]}"} >/dev/null 2>&1 || true
    printf '  Repair attempted. The test page below will help check whether printing works.\n'
  elif [ "$print_engine_health" = "unknown" ]; then
    printf '  Printer status could not be read. The test page below checks printing.\n'
  elif [ "$mac_queue_plan" != "nothing" ]; then
    printf '  The printer looks OK, but the print queue on this Mac is disabled.\n'
  else
    printf '  Everything looks OK.\n'
  fi
  # Last, so that no held job reaches the printer while it is being reset.
  apply_mac_queue_plan "$mac_queue_plan" "$queue"

  printf '\n'
  "$script_dir/prove-print.sh" ${queue_args[@]+"${queue_args[@]}"} ${host_args[@]+"${host_args[@]}"}
}

trap cleanup_temp_files EXIT
main "$@"
