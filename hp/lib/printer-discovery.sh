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

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

usage_error() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 2
}

# Empty, or nothing but spaces.
is_blank() {
  [ -z "${1//[[:space:]]/}" ]
}

have() {
  command -v "$1" >/dev/null 2>&1
}

url_decode() {
  local data="${1//+/ }"
  printf '%b' "${data//%/\\x}"
}

# Run a command for at most SECONDS, then print whatever it wrote.
run_for_seconds() {
  local seconds="$1"
  shift

  local tmp
  local pid
  local waited=0

  tmp="$(mktemp)"
  register_temp_file "$tmp"
  "$@" >"$tmp" 2>&1 &
  pid="$!"

  while kill -0 "$pid" 2>/dev/null && [ "$waited" -lt "$seconds" ]; do
    sleep 1
    waited=$((waited + 1))
  done

  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true

  cat "$tmp"
  rm -f "$tmp"
}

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

# The system default queue, else the first queue lpstat lists.
detect_default_queue() {
  local queue

  queue="$(lpstat -d 2>/dev/null | sed -n 's/^system default destination: //p' | head -n 1)"
  if [ -z "$queue" ]; then
    queue="$(lpstat -p 2>/dev/null | awk '/^printer / { print $2; exit }')"
  fi
  printf '%s' "$queue"
}

device_uri_for_queue() {
  local overview="$1"
  local queue="$2"

  printf '%s\n' "$overview" | awk -v q="$queue" '$1 == "device" && $3 == (q ":") { sub(/^device for [^:]+: /, ""); print; exit }'
}

bonjour_service_name() {
  local device_uri="$1"
  local name

  case "$device_uri" in
    dnssd://*) ;;
    *) return 0 ;;
  esac

  name="${device_uri#dnssd://}"
  name="${name%%._ipp._tcp.local.*}"
  url_decode "$name"
}

# Prints the dns-sd lookup transcript; the host is the last "reached at" line.
dnssd_lookup_service() {
  local timeout="$1"
  local service="$2"

  run_for_seconds "$timeout" dns-sd -L "$service" _ipp._tcp local.
}

host_from_dnssd_lookup() {
  local host

  host="$(printf '%s\n' "$1" | sed -n 's/.* can be reached at \([^:]*\):.*/\1/p' | tail -n 1)"
  printf '%s' "${host%.}"
}

host_from_ipp_uri() {
  printf '%s\n' "$1" | sed -En 's#^ipps?://([^/:?]*).*#\1#p' | head -n 1
}

# For a name that does not resolve, dns-sd -G prints 0.0.0.0 and "No Such Record".
first_ipv4() {
  printf '%s\n' "$1" | grep -v 'No Such Record' | grep -Eo '([0-9]{1,3}\.){3}[0-9]{1,3}' | grep -vx '0\.0\.0\.0' | head -n 1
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
    printf '%s\n' "$device_uri" | sed -En 's#^(ipps?|https?|socket|lpd)://([^/@]*@)?([^/:?]*).*#\3#p'
  elif have dns-sd; then
    host_from_dnssd_lookup "$(dnssd_lookup_service "$timeout" "$service_name")"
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
