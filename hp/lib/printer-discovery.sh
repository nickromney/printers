#!/usr/bin/env bash
#
# Shared helpers for finding a CUPS queue and the printer behind it.
# Sourced by printer-common.sh and prove-print.sh; defines functions only.

TEMP_FILES=()

register_temp_file() {
  TEMP_FILES+=("$1")
}

cleanup_temp_files() {
  local temp_file

  if [ "${TEMP_FILES[0]+set}" != "set" ]; then
    return 0
  fi

  for temp_file in "${TEMP_FILES[@]}"; do
    rm -f "$temp_file"
  done
}

# The message may name a host that the network gave.
die() {
  printable "ERROR: $*" >&2
  exit 1
}

usage_error() {
  printable "ERROR: $*" >&2
  exit 2
}

# Empty, or nothing but spaces.
is_blank() {
  [ -z "${1//[[:space:]]/}" ]
}

have() {
  command -v "$1" >/dev/null 2>&1
}

# Delete terminal control characters: a printer could use them to hide or fake
# lines. Newline and tab stay. C1 codes, as UTF-8, become "?".
strip_controls() {
  LC_ALL=C tr -d '\000-\010\013-\037\177' | LC_ALL=C sed $'s/\xc2[\x80-\x9f]/?/g'
}

# Print text that may come from the printer, safe to show in a terminal.
printable() {
  printf '%s\n' "$1" | strip_controls
}

# Prints the repair command for the printer that the options "$@" name, so that
# it does not fall back to the default queue.
repair_command() {
  printf './hp/repair.sh --execute'
  [ "$#" -eq 0 ] || printf ' %q' "$@"
}

url_decode() {
  printf '%b' "${1//%/\\x}"
}

# Run a command for at most SECONDS, then print whatever it wrote.
# A subshell with its own trap: background commands ignore Ctrl-C, and callers
# use $(...), where the script's own trap does not apply.
run_for_seconds() (
  seconds="$1"
  shift
  pid=""
  tmp=""
  waited=0

  trap '[ -z "$pid" ] || kill "$pid" 2>/dev/null; rm -f "$tmp"' EXIT
  tmp="$(mktemp)"
  "$@" >"$tmp" 2>&1 &
  pid="$!"

  while kill -0 "$pid" 2>/dev/null && [ "$waited" -lt "$seconds" ]; do
    sleep 1
    waited=$((waited + 1))
  done

  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true

  pid=""

  cat "$tmp"
)

extract_ipptool_value() {
  local raw="$1"
  local key="$2"

  printf '%s\n' "$raw" \
    | grep -E "^[[:space:]]*$key \\(" \
    | head -n 1 \
    | sed 's/^[^=]*= //'
}

ipp_query() {
  local host="$1"
  local test_name="$2"

  ipptool -T 10 -tv "ipp://$host/ipp/print" "/usr/share/cups/ipptool/$test_name.test" 2>&1 || true
}

# The system default queue, else every queue lpstat lists.
default_queue_candidates() {
  local queue

  queue="$(lpstat -d 2>/dev/null | sed -n 's/^system default destination: //p' | head -n 1)"
  if [ -n "$queue" ]; then
    printf '%s\n' "$queue"
  else
    lpstat -p 2>/dev/null | awk '/^printer / { print $2 }'
  fi
}

# Prints the default queue, else the only one. With several, says so and fails.
default_queue() {
  local queues

  queues="$(default_queue_candidates)"
  case "$queues" in
    *$'\n'*) usage_error "This Mac has several print queues and no default: ${queues//$'\n'/ }. Pass --queue NAME." ;;
  esac
  printf '%s' "$queues"
}

device_uri_for_queue() {
  local overview="$1"
  local queue="$2"

  printf '%s\n' "$overview" | awk -v q="$queue" '$1 == "device" && $3 == (q ":") { sub(/^device for [^:]+: /, ""); print; exit }'
}

# Prints "NAME._TYPE", still encoded, from SCHEME://NAME._TYPE._tcp.local./...
# TYPE is ipps or ipp for AirPrint queues, else e.g. pdl-datastream or printer.
bonjour_service() {
  local service

  case "$1" in
    *://*._tcp.*) ;;
    *) return 0 ;;
  esac

  service="${1#*://}"
  printf '%s' "${service%%._tcp.*}"
}

bonjour_service_name() {
  local service

  service="$(bonjour_service "$1")"
  url_decode "${service%.*}"
}

# Prints the dns-sd lookup transcript; the host is the last "reached at" line.
dnssd_lookup_service() {
  local timeout="$1"
  local device_uri="$2"
  local service

  service="$(bonjour_service "$device_uri")"
  run_for_seconds "$timeout" dns-sd -L "$(url_decode "${service%.*}")" "${service##*.}._tcp" local.
}

host_from_dnssd_lookup() {
  local host

  host="$(printf '%s\n' "$1" | sed -n 's/.* can be reached at \([^:]*\):.*/\1/p' | tail -n 1)"
  printf '%s' "${host%.}"
}

# Prints nothing for an IPv6 address in brackets, which the scripts do not support.
host_from_device_uri() {
  [ -z "$(bonjour_service "$1")" ] || return 0
  printf '%s\n' "$1" | sed -En 's#^(ipps?|https?|socket|lpd)://([^/@?]*@)?([^[/:?]*).*#\3#p'
}

# For a name that does not resolve, dns-sd -G prints 0.0.0.0 and "No Such Record".
first_ipv4() {
  printf '%s\n' "$1" | grep -v 'No Such Record' | grep -Eo '([0-9]{1,3}\.){3}[0-9]{1,3}' | grep -vx '0\.0\.0\.0' | head -n 1
}

# True when a dns-sd -G transcript holds any address, IPv4 or IPv6.
found_address() {
  printf '%s\n' "$1" | grep ' Add ' | grep -qv 'No Such Record'
}

is_ipv4() {
  printf '%s' "$1" | grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}$'
}

# The host a queue prints to, or nothing for a device with no network address.
host_for_device_uri() {
  local device_uri="$1"
  local timeout="$2"
  local service_name

  service_name="$(bonjour_service_name "$device_uri")"
  if [ -z "$service_name" ]; then
    host_from_device_uri "$device_uri"
  elif have dns-sd; then
    host_from_dnssd_lookup "$(dnssd_lookup_service "$timeout" "$device_uri")"
  fi
}

address_for_host() {
  if is_ipv4 "$1"; then
    printf '%s' "$1"
  elif [ -n "$1" ] && have dns-sd; then
    first_ipv4 "$(run_for_seconds "$2" dns-sd -G v4v6 "$1")"
  fi
}

# Host names ignore case and a trailing dot.
normal_host() {
  printf '%s' "${1%.}" | tr '[:upper:]' '[:lower:]'
}

# Prints each queue whose device is HOST, by name or by IPv4 address.
queues_for_host() {
  local wanted timeout="$2"
  local wanted_address queue device_uri device_host

  wanted="$(normal_host "$1")"
  wanted_address="$(address_for_host "$1" "$timeout")"
  while IFS=$'\t' read -r -u 3 queue device_uri; do
    device_host="$(host_for_device_uri "$device_uri" "$timeout")"
    [ -n "$device_host" ] || continue
    if [ "$(normal_host "$device_host")" = "$wanted" ] ||
      { [ -n "$wanted_address" ] && [ "$(address_for_host "$device_host" "$timeout")" = "$wanted_address" ]; }; then
      printf '%s\n' "$queue"
    fi
  done 3< <(lpstat -p -d -v 2>/dev/null | sed -n 's/^device for \([^:]*\): /\1'$'\t''/p')
}

# Prints the one queue for HOST. With none or several, says so and fails.
queue_for_host() {
  local queues

  queues="$(queues_for_host "$1" "$2")"
  case "$queues" in
    "") usage_error "No print queue on this Mac uses $1. Pass --queue NAME." ;;
    *$'\n'*) usage_error "Several print queues on this Mac use $1: ${queues//$'\n'/ }. Pass --queue NAME." ;;
  esac
  printf '%s' "$queues"
}
