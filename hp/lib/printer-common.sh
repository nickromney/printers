#!/usr/bin/env bash

set -u
set -o pipefail

lib_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=SCRIPTDIR/printer-discovery.sh
. "$lib_dir/printer-discovery.sh"

QUEUE=""
HOST=""
COMMUNITY="public"
OUTPUT_DIR=""
SAVE_RAW=0
TIMEOUT_SECONDS=4
MONITOR_PRINTING=0
MONITOR_INTERVAL=3
MONITOR_SAMPLES=20
PLAIN_OUTPUT=0
COMMAND="${HP_COMMAND_MODE:-diagnose}"
HELP_REQUESTED=0
PARSE_ERROR=""
REPAIR_ACTION_SELECTED=0
SEND_SOFT_RESET_PJL=0
EXPERIMENTAL_CLEAR_JOBS=0
CANCEL_CONNECTING=0

RESOLVED_IP=""
ENDPOINT_HOST=""
HOST_NOT_FOUND=0
RESET_TIMESTAMP=""
REPAIR_STEPS="soft-reset-pjl cancel-connecting experimental-clear-jobs"
REPAIR_STEP=""
REPAIR_STEPS_FINISHED=""
REPAIR_FAILURES=""
REPAIR_SKIPPED=""
BEFORE_JOB_LIST_XML=""
ONLY_IF_STUCK=""
HOLD_BACK_REASON=""
STILL_WRONG=0
STUCK_RECHECK_SECONDS="${HP_STUCK_RECHECK_SECONDS:-5}"

CANCEL_CONNECTING_TIMESTAMP=""
CANCEL_CONNECTING_HTTP_CODE=""
CANCEL_CONNECTING_NOT_SENT=""
CANCEL_CONNECTING_PRE_CONFIG_XML=""
CANCEL_CONNECTING_POST_CONFIG_XML=""
CANCEL_CONNECTING_PRE_STATUS_XML=""
CANCEL_CONNECTING_POST_STATUS_XML=""
CANCEL_CONNECTING_PRE_SUBSCRIPTION_XML=""
CANCEL_CONNECTING_POST_SUBSCRIPTION_XML=""

EXPERIMENTAL_ACTION_LOG=""
POST_ACTION_JOB_LIST_XML=""
POST_ACTION_STATUS_XML=""
POST_ACTION_IPP_RAW=""
POST_ACTION_JOB_LIST_SUMMARY=""
POST_ACTION_STATUS_CATEGORY=""
POST_ACTION_IPP_STATE=""
POST_ACTION_IPP_REASONS=""
POST_ACTION_IPP_QUEUED=""

MONITOR_LAST_ACTIVE=0

# Endpoints read for the --plain summary: VARIABLE|path|raw capture name.
# Plain mode saves no HP captures, so the third column is empty. It does save the IPP ones.
HP_PLAIN_ENDPOINTS="
PRODUCT_STATUS_XML|/DevMgmt/ProductStatusDyn.xml|
PRODUCT_LOGS_XML|/DevMgmt/ProductLogsDyn.xml|
PRODUCT_USAGE_XML|/DevMgmt/ProductUsageDyn.xml|
CONSUMABLE_XML|/DevMgmt/ConsumableConfigDyn.xml|
EPRINT_CONFIG_XML|/ePrint/ePrintConfigDyn.xml|
CONSUMABLE_SUBSCRIPTION_INFO_XML|/ConsumableSubscription/Info|
HP_JOB_LIST_XML|/Jobs/JobList|
"

HP_REPORT_ENDPOINTS="
DISCOVERY_XML|/DevMgmt/DiscoveryTree.xml|20-discovery-tree.xml
PRODUCT_STATUS_XML|/DevMgmt/ProductStatusDyn.xml|21-product-status.xml
PRODUCT_LOGS_XML|/DevMgmt/ProductLogsDyn.xml|22-product-logs.xml
PRODUCT_USAGE_XML|/DevMgmt/ProductUsageDyn.xml|23-product-usage.xml
CONSUMABLE_XML|/DevMgmt/ConsumableConfigDyn.xml|24-consumable-config.xml
PRODUCT_CONFIG_XML|/DevMgmt/ProductConfigDyn.xml|25-product-config.xml
NETAPPS_DYN_XML|/DevMgmt/NetAppsDyn.xml|26-netapps-dyn.xml
SECURITY_DYN_XML|/DevMgmt/SecurityDyn.xml|27-security-dyn.xml
FIRMWARE_UPDATE_DYN_XML|/FirmwareUpdate/FirmwareUpdateDyn.xml|40-firmware-update-dyn.xml
FIRMWARE_UPDATE_STATE_XML|/FirmwareUpdate/WebFWUpdate/State|41-firmware-update-state.xml
FIRMWARE_UPDATE_CONFIG_XML|/FirmwareUpdate/WebFWUpdate/Config|42-firmware-update-config.xml
EPRINT_CONFIG_XML|/ePrint/ePrintConfigDyn.xml|43-eprint-config.xml
EPRINT_CLAIM_STATUS_XML|/ePrint/ClaimStatus|44-eprint-claim-status.xml
EPRINT_CONNECTION_REASON_XML|/ePrint/ConnectionStateReason|45-eprint-connection-state-reason.xml
CONSUMABLE_SUBSCRIPTION_INFO_XML|/ConsumableSubscription/Info|45a-consumable-subscription-info.xml
EVENT_TABLE_XML|/EventMgmt/EventTable|46-event-table.xml
HP_JOB_LIST_XML|/Jobs/JobList|47-jobs-joblist.xml
"

# VARIABLE|source variable|extractor|tag
HP_FIELDS="
STATUS_CATEGORY|PRODUCT_STATUS_XML|extract_tag_value|pscat:StatusCategory
STATUS_STRING_ID|PRODUCT_STATUS_XML|extract_tag_value|locid:StringId
STATUS_MODIFICATION_NUMBER|PRODUCT_STATUS_XML|extract_tag_value|dd:ModificationNumber
TOTAL_IMPRESSIONS|PRODUCT_USAGE_XML|extract_first_element_value|dd:TotalImpressions
DUPLEX_SHEETS|PRODUCT_USAGE_XML|extract_first_element_value|dd:DuplexSheets
JAM_EVENTS|PRODUCT_USAGE_XML|extract_first_element_value|dd:JamEvents
MISPICK_EVENTS|PRODUCT_USAGE_XML|extract_first_element_value|dd:MispickEvents
WIRELESS_IMPRESSIONS|PRODUCT_USAGE_XML|extract_first_element_value|dd:WirelessNetworkImpressions
SUBSCRIPTION_LEVEL|CONSUMABLE_XML|extract_tag_value|ccdyn:MarkingAgentSubscriptionLevel
FIRMWARE_REVISION|PRODUCT_CONFIG_XML|extract_product_information_value|dd:Revision
FIRMWARE_DATE|PRODUCT_CONFIG_XML|extract_product_information_value|dd:Date
SERVICE_ID|PRODUCT_CONFIG_XML|extract_tag_value|dd:ServiceID
DEVICE_TIMESTAMP|PRODUCT_CONFIG_XML|extract_tag_value|dd:TimeStamp
POWER_SAVE_MODE|PRODUCT_CONFIG_XML|extract_tag_value|dd:PowerSave
DNS_SD_DOMAIN|NETAPPS_DYN_XML|extract_tag_value|dd3:DomainName
PROXY_URI|NETAPPS_DYN_XML|extract_first_element_value|dd:ResourceURI
PROXY_PORT|NETAPPS_DYN_XML|extract_tag_value|dd:Port
FAILSAFE_STATE|SECURITY_DYN_XML|extract_tag_value|security:State
FW_AUTO_CHECK|FIRMWARE_UPDATE_CONFIG_XML|extract_tag_value|fwudyn:AutomaticCheck
FW_AUTO_UPDATE|FIRMWARE_UPDATE_CONFIG_XML|extract_tag_value|fwudyn:AutomaticUpdate
FW_STATUS|FIRMWARE_UPDATE_STATE_XML|extract_tag_value|fwudyn:Status
EPRINT_EMAIL_SERVICE|EPRINT_CONFIG_XML|extract_tag_value|ep:EmailService
EPRINT_SIP_SERVICE|EPRINT_CONFIG_XML|extract_tag_value|ep:SipService
EPRINT_MOBILE_APPS_SERVICE|EPRINT_CONFIG_XML|extract_tag_value|ep:MobileAppsService
EPRINT_REGISTRATION_STATE|EPRINT_CONFIG_XML|extract_tag_value|ep:RegistrationState
EPRINT_XMPP_STATE|EPRINT_CONFIG_XML|extract_tag_value|ep:XMPPConnectionState
EPRINT_SIGNALING_STATE|EPRINT_CONFIG_XML|extract_tag_value|ep:SignalingConnectionState
EPRINT_CLAIM_STATE|EPRINT_CLAIM_STATUS_XML|extract_tag_value|ep:Status
CONSUMABLE_SUBSCRIPTION_STATUS|CONSUMABLE_SUBSCRIPTION_INFO_XML|extract_tag_value|cs:Status
CONSUMABLE_SUBSCRIPTION_LAST_RECEIVED|CONSUMABLE_SUBSCRIPTION_INFO_XML|extract_tag_value|cs:ReceivedDate
CONSUMABLE_SUBSCRIPTION_LAST_CONNECTED|CONSUMABLE_SUBSCRIPTION_INFO_XML|extract_tag_value|cs:ConnectionDate
"

IPP_FIELDS="
IPP_STATE|printer-state
IPP_STATE_REASONS|printer-state-reasons
IPP_ACCEPTING|printer-is-accepting-jobs
IPP_QUEUED|queued-job-count
IPP_UPTIME|printer-up-time
IPP_ALERT|printer-alert
IPP_ALERT_DESCRIPTION|printer-alert-description
IPP_MARKER_NAMES|marker-names
IPP_MARKER_LEVELS|marker-levels
"

usage() {
  if [ "$COMMAND" = "repair" ]; then
    cat <<'EOF'
Usage:
  ./repair.sh --execute [options]
  ./repair.sh --fix [options]
  ./repair.sh --help

Description:
  Run the inspection flow plus the full repair recipe.

Shared options:
  --queue NAME          CUPS queue name to inspect.
  --host HOST           Printer hostname or IPv4 address.
  --community STRING    SNMP community string. Default: public
  --save-raw            Save raw responses into a timestamped directory.
  --output-dir DIR      Directory for raw responses. Implies --save-raw.
  --timeout SECONDS     Timeout used for dns-sd lookups. Default: 4
  --monitor-printing    Sample queue + printer state repeatedly during a job.
  --interval SECONDS    Monitor sample interval. Default: 3
  --samples COUNT       Maximum monitor samples. Default: 20

Repair recipe:
  --execute, --fix      Run the full best-effort repair recipe.
                        Sends a soft PJL reset, disables HP web services if
                        the printer clearly reports them as not connected, and
                        cancels print jobs that were processing before the
                        reset and still are. This also ends a job that is
                        printing normally. Leaves the printer unreset while it
                        copies, scans or faxes. If the job list cannot be read,
                        the reset is still sent and may end any job, copies,
                        scans and faxes included. Exits 1 if a step failed.
  --only-if-stuck JOBS  Used by lucky.sh. Look again right before a change, and
                        change nothing unless the printer is still stuck or
                        degraded and its print jobs are still JOBS, as listed
                        by processing_print_jobs in diagnostics.sh --plain, or
                        "none". Exits 1 if it holds back and a fault remains.
                        A job that starts between the last look and the change,
                        a moment later, can still be lost.

Other:
  -h, --help            Show this help text.
  --plain               Emit a stable machine-readable summary and skip prose.

Examples:
  ./repair.sh --execute --host 192.0.2.25 --save-raw
  ./repair.sh --fix --host 192.0.2.25 --plain
EOF
  else
    cat <<'EOF'
Usage:
  ./diagnostics.sh [options]
  ./diagnostics.sh diagnose [options]

Description:
  Read-only printer, queue, and service inspection.

Shared options:
  --queue NAME          CUPS queue name to inspect.
  --host HOST           Printer hostname or IPv4 address.
  --community STRING    SNMP community string. Default: public
  --save-raw            Save raw responses into a timestamped directory.
  --output-dir DIR      Directory for raw responses. Implies --save-raw.
  --timeout SECONDS     Timeout used for dns-sd lookups. Default: 4
  --monitor-printing    Sample queue + printer state repeatedly during a job.
  --interval SECONDS    Monitor sample interval. Default: 3
  --samples COUNT       Maximum monitor samples. Default: 20

Other:
  -h, --help            Show this help text.
  --plain               Emit a stable machine-readable summary and skip prose.

Examples:
  ./diagnostics.sh --queue HP_Test_Series__ABC123_ --save-raw
  ./diagnostics.sh --host 192.0.2.25 --output-dir ./diagnostics-output
  ./diagnostics.sh --monitor-printing --interval 3 --samples 20 --save-raw
EOF
  fi
}

note() {
  printable "$*"
}

warn() {
  printable "WARN: $*" >&2
}

section() {
  printf '\n== %s ==\n' "$1"
}

# Print "label:" and the body when BODY is non-empty, else "label: EMPTY_TEXT".
note_block() {
  local label="$1"
  local body="$2"
  local empty_text="$3"

  if [ -n "$body" ]; then
    note "$label:"
    printable "$body"
  else
    note "$label: $empty_text"
  fi
}

now_stamp() {
  date '+%Y-%m-%d %H:%M:%S %Z'
}

# ---- transport ----

send_soft_reset_pjl() {
  local target_host="$1"

  have nc || die "nc is required for the repair recipe"
  printf '\033%%-12345X@PJL\r\n@PJL RESET\r\n\033%%-12345X' | nc -w 2 "$target_host" 9100
}

# curl reads [1-9] and {a,b} in an address as a list unless --globoff is given.
http_put_xml() {
  local url="$1"
  local payload="$2"
  local response_file="$3"

  # Longer than fetch_url: the printer may still be coming back from a reset.
  curl -sS --globoff --max-time 30 -o "$response_file" -w '%{http_code}' \
    -X PUT \
    -H 'Content-Type: text/xml' \
    --data-binary "$payload" \
    "$url"
}

send_hp_job_cancel_put() {
  local target_host="$1"
  local job_url="$2"
  local response_file="$3"

  http_put_xml "http://$target_host$job_url" '<?xml version="1.0" encoding="UTF-8"?>
<j:Job xmlns:j="http://www.hp.com/schemas/imaging/con/ledm/jobs/2009/04/30">
  <j:JobState>Canceled</j:JobState>
</j:Job>' "$response_file"
}

send_eprint_disable_put() {
  local target_host="$1"
  local response_file="$2"

  http_put_xml "http://$target_host/ePrint/ePrintConfigDyn.xml" '<?xml version="1.0" encoding="UTF-8"?>
<ep:ePrintConfigDyn xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:dd="http://www.hp.com/schemas/imaging/con/dictionaries/1.0/" xmlns:ep="http://www.hp.com/schemas/imaging/con/eprint/2010/04/30" xsi:schemaLocation="http://www.hp.com/schemas/imaging/con/eprint/2010/04/30 ../../schemas/ePrintConfigDyn.xsd">
  <dd:Version>
    <dd:Revision>SVN-IPG-LEDM.533</dd:Revision>
    <dd:Date>2012-08-29</dd:Date>
  </dd:Version>
  <ep:CloudConfiguration>
    <ep:EmailService>disabled</ep:EmailService>
    <ep:SipService>disabled</ep:SipService>
    <ep:MobileAppsService>disabled</ep:MobileAppsService>
  </ep:CloudConfiguration>
  <ep:RegistrationState>unregistered</ep:RegistrationState>
  <ep:XMPPConnectionState>disconnected</ep:XMPPConnectionState>
  <ep:BeaconState>disabled</ep:BeaconState>
</ep:ePrintConfigDyn>' "$response_file"
}

# Run a PUT sender with a temp response file; prints "http_code<TAB>body".
# A subshell, so that its trap removes the file even when interrupted.
put_with_response() (
  response_file=""
  trap 'rm -f "$response_file"' EXIT
  response_file="$(mktemp)"
  http_code="$("$@" "$response_file" 2>&1 || true)"
  body="$(cat "$response_file" 2>/dev/null || true)"
  printf '%s\t%s' "$http_code" "$body"
)

save_raw() {
  local name="$1"
  local content="$2"

  if [ "$SAVE_RAW" -ne 1 ]; then
    return 0
  fi

  mkdir -p "$OUTPUT_DIR"
  printf '%s\n' "$content" >"$OUTPUT_DIR/$name"
}

fetch_url() {
  local path="$1"

  if [ -z "${ENDPOINT_HOST:-}" ]; then
    return 1
  fi

  curl -sS --globoff --max-time 10 "http://$ENDPOINT_HOST$path" 2>/dev/null
}

http_status() {
  curl -sS --globoff --max-time 10 -o /dev/null -w '%{http_code}' "http://$ENDPOINT_HOST$1" 2>/dev/null
}

# Fetch each VARIABLE|path|raw-name row into VARIABLE, saving raw captures.
fetch_endpoints() {
  local var path raw_name

  while IFS='|' read -r var path raw_name; do
    [ -n "$var" ] || continue
    printf -v "$var" '%s' "$(fetch_url "$path" || true)"
    if [ -n "$ENDPOINT_HOST" ] && [ -n "$raw_name" ]; then
      save_raw "$raw_name" "${!var}"
    fi
  done <<EOF
$1
EOF
}

clear_endpoint_variables() {
  local var _rest

  while IFS='|' read -r var _rest; do
    [ -z "$var" ] || printf -v "$var" '%s' ""
  done <<EOF
$1
EOF
}

# ---- parsing ----

extract_tag_value() {
  local xml="$1"
  local tag="$2"

  printf '%s\n' "$xml" \
    | sed -n "s|.*<$tag>\\([^<]*\\)</$tag>.*|\\1|p" \
    | head -n 1
}

extract_first_element_value() {
  local xml="$1"
  local tag="$2"

  printf '%s\n' "$xml" | awk -v t="$tag" '
    $0 ~ "<" t "([[:space:]][^>]*)?>" {
      line = $0
      sub(".*<" t "([[:space:]][^>]*)?>", "", line)
      sub("</" t ">.*", "", line)
      print line
      exit
    }
  '
}

extract_block_tag_value() {
  local xml="$1"
  local start_tag="$2"
  local end_tag="$3"
  local target_tag="$4"

  printf '%s\n' "$xml" | awk -v start="$start_tag" -v end="$end_tag" -v tag="$target_tag" '
    index($0, "<" start ">") { in_block = 1 }
    in_block && $0 ~ "<" tag "([[:space:]][^>]*)?>" {
      line = $0
      sub(".*<" tag "([[:space:]][^>]*)?>", "", line)
      sub("</" tag ">.*", "", line)
      print line
      exit
    }
    index($0, "</" end ">") { in_block = 0 }
  '
}

extract_product_information_value() {
  extract_block_tag_value "$1" "prdcfgdyn:ProductInformation" "prdcfgdyn:ProductInformation" "$2"
}

# Apply each VARIABLE|source|extractor|tag row.
extract_fields() {
  local var source extractor tag

  while IFS='|' read -r var source extractor tag; do
    [ -n "$var" ] || continue
    printf -v "$var" '%s' "$("$extractor" "${!source}" "$tag")"
  done <<EOF
$1
EOF
}

extract_ipp_fields() {
  local raw="$1"
  local var key

  while IFS='|' read -r var key; do
    [ -n "$var" ] || continue
    printf -v "$var" '%s' "$(extract_ipptool_value "$raw" "$key")"
  done <<EOF
$IPP_FIELDS
EOF
}

# Print CUPS log (mode=log) or lpstat job (mode=jobs) lines that are
# newer (when=recent) or older (when=older) than HOURS.
filter_lines_by_age() {
  local mode="$1"
  local when="$2"
  local hours="$3"
  local lines="$4"

  FILTER_MODE="$mode" FILTER_WHEN="$when" FILTER_HOURS="$hours" perl -MTime::Piece -e '
    use strict;
    use warnings;

    my %formats = (
      log  => [qr/^[EW] \[(\d{2}\/[A-Z][a-z]{2}\/\d{4}:\d{2}:\d{2}:\d{2} [+-]\d{4})\]/, "%d/%b/%Y:%H:%M:%S %z"],
      jobs => [qr/^\S+\s+\S+\s+\d+\s+([A-Z][a-z]{2}\s+[A-Z][a-z]{2}\s+\d{1,2}\s+\d{2}:\d{2}:\d{2}\s+\d{4})$/, "%a %b %d %H:%M:%S %Y"],
    );
    my ($pattern, $format) = @{ $formats{$ENV{FILTER_MODE}} };
    my $limit = ($ENV{FILTER_HOURS} || 24) * 3600;
    # lpstat prints local time; the CUPS log carries its own offset.
    my $clock = $ENV{FILTER_MODE} eq "jobs" ? localtime : gmtime;
    my $want_recent = $ENV{FILTER_WHEN} eq "recent";
    my $now = time;

    while (my $line = <STDIN>) {
      chomp $line;
      next unless $line =~ $pattern;
      my $ts = eval { $clock->strptime($1, $format)->epoch };
      next if !defined $ts;
      my $is_recent = ($now - $ts) <= $limit;
      print "$line\n" if $is_recent == $want_recent;
    }
  ' <<EOF
$lines
EOF
}

extract_product_error_log() {
  local xml="$1"

  printf '%s\n' "$xml" | perl -0ne '
    while (/<pldyn:ErrorLog\b[^>]*>(.*?)<\/pldyn:ErrorLog>/sg) {
      my $block = $1;
      $block =~ s/&amp;/&/g;
      $block =~ s/&lt;/</g;
      $block =~ s/&gt;/>/g;
      $block =~ s/&quot;/"/g;
      $block =~ s/^\s+|\s+$//g;
      for my $line (split /\r?\n/, $block) {
        $line =~ s/^\s+|\s+$//g;
        print "$line\n" if length $line;
      }
    }
  '
}

# ipptool prints "-- separator --" between jobs. Printers choose the attribute
# order and may leave the impression counts out.
extract_jobs_summary() {
  local raw="$1"

  printf '%s\n' "$raw" | awk '
    function finish_job() {
      if (job_id != "") {
        printf "job-id=%s job-name=%s job-state=%s reasons=%s impressions=%s/%s\n", job_id, job_name, job_state, job_reasons, impressions_completed, impressions_total
      }
      job_id = job_name = job_state = job_reasons = ""
      impressions_completed = impressions_total = "unknown"
    }
    BEGIN { finish_job() }
    END { finish_job() }
    /^[[:space:]]*-- separator --/ { finish_job() }
    /^[[:space:]]*job-id \(integer\) = / {
      sub(/^[^=]*= /, "")
      job_id = $0
    }
    /^[[:space:]]*job-name \(/ {
      sub(/^[^=]*= /, "")
      job_name = $0
    }
    /^[[:space:]]*job-state \(enum\) = / {
      sub(/^[^=]*= /, "")
      job_state = $0
    }
    /^[[:space:]]*job-state-reasons/ {
      sub(/^[^=]*= /, "")
      job_reasons = $0
    }
    /^[[:space:]]*job-impressions-completed \(integer\) = / {
      sub(/^[^=]*= /, "")
      impressions_completed = $0
    }
    /^[[:space:]]*job-impressions \(integer\) = / {
      sub(/^[^=]*= /, "")
      impressions_total = $0
    }
  '
}

count_matching_lines() {
  local text="$1"
  local pattern="$2"

  printf '%s\n' "$text" | awk -v re="$pattern" '$0 ~ re { count++ } END { print count + 0 }'
}

# Only print jobs: a copy, scan or fax is somebody's work at the printer.
extract_processing_print_job_urls() {
  extract_hp_job_list_summary "$1" \
    | awk '/ category=Print state=Processing / { sub(/^job-url=/, ""); sub(/ .*/, ""); print }'
}

# Prints "URL (CATEGORY)" for every other processing job, comma-separated.
name_other_processing_jobs() {
  extract_hp_job_list_summary "$1" | awk '
    / state=Processing / && !/ category=Print / {
      url = category = $0
      sub(/^job-url=/, "", url)
      sub(/ category=.*/, "", url)
      sub(/.* category=/, "", category)
      sub(/ state=.*/, "", category)
      printf "%s%s (%s)", separator, url, (category == "" ? "no category" : category)
      separator = ", "
    }
  '
}

extract_hp_job_list_summary() {
  local xml="$1"

  printf '%s\n' "$xml" | awk '
    function value(tag,   line) {
      line = $0
      sub(".*<" tag ">", "", line)
      sub("<.*", "", line)
      return line
    }
    /<j:Job>/ { url = ""; category = ""; state = ""; update = "" }
    /<j:JobUrl>/ { url = value("j:JobUrl") }
    /<j:JobCategory>/ { category = value("j:JobCategory") }
    /<j:JobState>/ { state = value("j:JobState") }
    /<j:JobStateUpdate>/ { update = value("j:JobStateUpdate") }
    /<\/j:Job>/ {
      if (url != "") {
        printf "job-url=%s category=%s state=%s update=%s\n", url, category, state, update
      }
    }
  '
}

extract_event_table_summary() {
  local xml="$1"

  printf '%s\n' "$xml" | awk '
    /<ev:Event>/ {
      category = ""
      stamp = ""
    }
    /<dd:UnqualifiedEventCategory>/ {
      sub(/.*<dd:UnqualifiedEventCategory>/, "")
      sub(/<.*/, "")
      category = $0
    }
    /<dd:AgingStamp>/ {
      sub(/.*<dd:AgingStamp>/, "")
      sub(/<.*/, "")
      stamp = $0
    }
    /<\/ev:Event>/ {
      if (category != "") {
        printf "event=%s aging-stamp=%s\n", category, stamp
      }
    }
  '
}

extract_discovery_endpoints() {
  printf '%s\n' "$1" | awk '
    /<dd:ResourceURI>/ {
      line = $0
      sub(/.*<dd:ResourceURI>/, "", line)
      sub(/<\/dd:ResourceURI>.*/, "", line)
      print line
    }
  ' | grep '^/DevMgmt/' || true
}

extract_product_log_events() {
  printf '%s\n' "$1" | awk '
    /<pldyn:Event>/ {
      seq = ""
      occ = ""
      code = ""
    }
    /<dd:SequenceNumber>/ {
      sub(/.*<dd:SequenceNumber>/, "")
      sub(/<.*/, "")
      seq = $0
    }
    /<dd:EventOccurrences>/ {
      sub(/.*<dd:EventOccurrences>/, "")
      sub(/<.*/, "")
      occ = $0
    }
    /<dd:EventCode>/ {
      sub(/.*<dd:EventCode>/, "")
      sub(/<.*/, "")
      code = $0
    }
    /<\/pldyn:Event>/ {
      if (code != "") {
        printf "event-code=%s sequence=%s occurrences=%s\n", code, seq, occ
      }
    }
  '
}

extract_consumable_summary() {
  printf '%s\n' "$1" | awk '
    /<ccdyn:ConsumableInfo>/ {
      label = ""
      pct = ""
      measured = ""
      state = ""
    }
    /<dd:ConsumableLabelCode>/ {
      sub(/.*<dd:ConsumableLabelCode>/, "")
      sub(/<.*/, "")
      label = $0
    }
    /<dd:ConsumablePercentageLevelRemaining>/ {
      sub(/.*<dd:ConsumablePercentageLevelRemaining>/, "")
      sub(/<.*/, "")
      pct = $0
    }
    /<dd:MeasuredQuantityState>/ {
      sub(/.*<dd:MeasuredQuantityState>/, "")
      sub(/<.*/, "")
      measured = $0
    }
    /<dd:ConsumableState>/ {
      sub(/.*<dd:ConsumableState>/, "")
      sub(/<.*/, "")
      state = $0
    }
    /<\/ccdyn:ConsumableInfo>/ {
      if (label != "") {
        printf "%s: %s%% (%s, %s)\n", label, pct, state, measured
      }
    }
  '
}

extract_snmp_supplies_summary() {
  printf '%s\n' "$1" | awk -F' = ' '
    /43\.11\.1\.1\.6\.1\./ {
      idx = $1
      sub(/.*43\.11\.1\.1\.6\.1\./, "", idx)
      name = $2
      sub(/^STRING: /, "", name)
      gsub(/"/, "", name)
      names[idx] = name
    }
    /43\.11\.1\.1\.9\.1\./ {
      idx = $1
      sub(/.*43\.11\.1\.1\.9\.1\./, "", idx)
      level = $2
      sub(/^INTEGER: /, "", level)
      levels[idx] = level
    }
    END {
      for (i = 1; i <= 16; i++) {
        if (names[i] != "") {
          printf "%s: %s%%\n", names[i], levels[i]
        }
      }
    }
  '
}

first_line() {
  printf '%s\n' "$1" | head -n 1
}

# First line of lpstat -l output with tabs and runs of spaces collapsed.
queue_status_line() {
  printf '%s\n' "$1" | head -n 1 | tr '\t' ' ' | sed 's/  */ /g'
}

# ---- argument parsing ----

set_parse_error() {
  PARSE_ERROR="${PARSE_ERROR:-$1}"
}

set_value_option() {
  case "$1" in
    --queue) QUEUE="$2" ;;
    --host) HOST="$2" ;;
    --community) COMMUNITY="$2" ;;
    --output-dir) OUTPUT_DIR="$2"; SAVE_RAW=1 ;;
    --timeout) TIMEOUT_SECONDS="$2" ;;
    --interval) MONITOR_INTERVAL="$2" ;;
    --samples) MONITOR_SAMPLES="$2" ;;
    --only-if-stuck)
      ONLY_IF_STUCK="$2"
      [ "$COMMAND" = "repair" ] || set_parse_error "repair actions are available in repair.sh"
      ;;
  esac
}

handle_subcommand() {
  case "$1:$COMMAND" in
    diagnose:diagnose) ;;
    repair:diagnose) set_parse_error "repair actions are available in repair.sh" ;;
    *) set_parse_error "repair.sh does not take a subcommand" ;;
  esac
}

handle_repair_flag() {
  if [ "$COMMAND" = "repair" ]; then
    SEND_SOFT_RESET_PJL=1
    EXPERIMENTAL_CLEAR_JOBS=1
    CANCEL_CONNECTING=1
    REPAIR_ACTION_SELECTED=1
  else
    set_parse_error "repair actions are available in repair.sh"
  fi
}

parse_args() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      diagnose|repair) handle_subcommand "$1" ;;
      --queue|--host|--community|--output-dir|--timeout|--interval|--samples|--only-if-stuck)
        if is_blank "${2:-}"; then
          set_parse_error "$1 requires a value"
        else
          set_value_option "$1" "$2"
          shift
        fi
        ;;
      --save-raw) SAVE_RAW=1 ;;
      --monitor-printing) MONITOR_PRINTING=1 ;;
      --plain) PLAIN_OUTPUT=1 ;;
      --execute|--fix) handle_repair_flag ;;
      -h|--help) HELP_REQUESTED=1 ;;
      *) set_parse_error "Unknown option: $1" ;;
    esac
    shift
  done
}

exit_early_for_help_or_errors() {
  if [ "$HELP_REQUESTED" -eq 1 ]; then
    usage
    exit 0
  fi

  [ -z "$PARSE_ERROR" ] || usage_error "$PARSE_ERROR"

  if [ "$COMMAND" = "repair" ] && [ "$REPAIR_ACTION_SELECTED" -eq 0 ]; then
    usage
    exit 0
  fi
}

# ---- discovery ----

collect_cups_state() {
  CUPS_OVERVIEW="$(lpstat -p -d -v 2>/dev/null || true)"
  QUEUE_DETAIL="$(lpstat -l -p "$QUEUE" 2>/dev/null || true)"
  # Job dates follow the locale; filter_lines_by_age reads the C form.
  ALL_JOBS="$(LC_ALL=C lpstat -W all -o "$QUEUE" 2>/dev/null || true)"
  RECENT_JOBS="$(filter_lines_by_age jobs recent 24 "$ALL_JOBS")"
  OLDER_JOBS="$(filter_lines_by_age jobs older 24 "$ALL_JOBS" | tail -n 10)"

  save_raw "01-cups-overview.txt" "$CUPS_OVERVIEW"
  save_raw "02-queue-detail.txt" "$QUEUE_DETAIL"
  save_raw "03-recent-jobs.txt" "$RECENT_JOBS"
  save_raw "03-all-jobs.txt" "$ALL_JOBS"

  PRINTER_DESCRIPTION="$(printf '%s\n' "$QUEUE_DETAIL" | sed -n 's/^[[:space:]]*Description: //p' | head -n 1)"
  DEVICE_URI="$(device_uri_for_queue "$CUPS_OVERVIEW" "$QUEUE")"
  SERVICE_NAME="$(bonjour_service_name "$DEVICE_URI")"
  QUEUE_STATUS_LINE="$(queue_status_line "$QUEUE_DETAIL")"
}

resolve_printer_host() {
  local lookup resolve

  if [ -z "$HOST" ] && [ -n "$SERVICE_NAME" ] && have dns-sd; then
    lookup="$(dnssd_lookup_service "$TIMEOUT_SECONDS" "$DEVICE_URI")"
    HOST="$(host_from_dnssd_lookup "$lookup")"
    save_raw "04-dnssd-lookup.txt" "$lookup"
  fi

  # An lpd address is often a shared print server, so it needs --host.
  case "$DEVICE_URI" in
    lpd://*) ;;
    *) [ -n "$HOST" ] || HOST="$(host_from_device_uri "$DEVICE_URI")" ;;
  esac

  if [ -n "$HOST" ] && have dns-sd; then
    resolve="$(run_for_seconds "$TIMEOUT_SECONDS" dns-sd -G v4v6 "$HOST")"
    RESOLVED_IP="$(first_ipv4 "$resolve")"
    found_address "$resolve" || HOST_NOT_FOUND=1
    save_raw "05-dnssd-resolve.txt" "$resolve"
  fi

  if [ -z "$RESOLVED_IP" ] && is_ipv4 "$HOST"; then
    RESOLVED_IP="$HOST"
    HOST_NOT_FOUND=0
  fi

  ENDPOINT_HOST="${RESOLVED_IP:-$HOST}"
}

require_endpoint_host() {
  [ -n "$ENDPOINT_HOST" ] || die "No printer address was found from the queue, so nothing was repaired. Name the printer with --host."
  [ "$HOST_NOT_FOUND" -eq 0 ] || die "No address was found for $HOST, so nothing was repaired. Check the name and that the printer is on."
}

repair_step_failed() {
  REPAIR_FAILURES="${REPAIR_FAILURES}$1"$'\n'
  warn "Repair step failed: $1 ($2)"
}

repair_step_skipped() {
  REPAIR_SKIPPED="${REPAIR_SKIPPED}$1: $2"$'\n'
  printable "NOTE: Repair step left out: $1: $2" >&2
}

# Prints why STEP was left out, or nothing.
skip_reason() {
  printf '%s' "$REPAIR_SKIPPED" | sed -n "s/^$1: //p"
}

# ---- repair recipe ----

run_soft_reset() {
  local result other_jobs

  other_jobs="$(name_other_processing_jobs "$BEFORE_JOB_LIST_XML")"
  if [ -n "$other_jobs" ]; then
    repair_step_skipped soft-reset-pjl "the printer is busy with a job that is not a print job: $other_jobs"
    return 0
  fi

  job_list_was_read "$BEFORE_JOB_LIST_XML" ||
    printf 'NOTE: The job list could not be read, so the reset may end any job in progress, copies, scans and faxes included.\n' >&2

  RESET_TIMESTAMP="$(now_stamp)"
  if ! result="$(send_soft_reset_pjl "$ENDPOINT_HOST" 2>&1)"; then
    RESET_TIMESTAMP=""
    repair_step_failed soft-reset-pjl "${result:-no connection to $ENDPOINT_HOST port 9100}"
  fi
  save_raw "07-soft-reset-pjl.txt" "timestamp=${RESET_TIMESTAMP:-not sent}
target=$ENDPOINT_HOST
$result"
}

fetch_cancel_connecting_snapshot() {
  local phase="$1"

  fetch_endpoints "
CANCEL_CONNECTING_${phase}_CONFIG_XML|/ePrint/ePrintConfigDyn.xml|
CANCEL_CONNECTING_${phase}_STATUS_XML|/DevMgmt/ProductStatusDyn.xml|
CANCEL_CONNECTING_${phase}_SUBSCRIPTION_XML|/ConsumableSubscription/Info|
"
}

# Set the EPRINT_* fields from one reading of ePrintConfigDyn.xml.
read_eprint_state() {
  # shellcheck disable=SC2034 # read by extract_fields, by name
  EPRINT_CONFIG_XML="$1"
  extract_fields "$(printf '%s\n' "$HP_FIELDS" | grep '|EPRINT_CONFIG_XML|')"
}

subscription_has_warning() {
  case "$(extract_tag_value "$CANCEL_CONNECTING_PRE_SUBSCRIPTION_XML" "cs:Status")" in
    *Warning*) return 0 ;;
  esac
  return 1
}

# Prints why HP web services should be left as they are, or nothing.
# Turning them off unregisters the printer, which this script cannot undo.
reason_to_keep_web_services() {
  if eprint_services_disabled; then
    printf 'they are already disabled'
  elif ! eprint_state_is_clear; then
    printf 'their state is not clear (registration %s, XMPP %s, signaling %s)' \
      "${EPRINT_REGISTRATION_STATE:-not reported}" "${EPRINT_XMPP_STATE:-not reported}" "${EPRINT_SIGNALING_STATE:-not reported}"
  elif eprint_fully_connected && ! subscription_has_warning; then
    printf 'they are connected'
  fi
}

# A reading taken after the reset may only show the reset, so take it before.
read_state_before_repair() {
  BEFORE_JOB_LIST_XML="$(fetch_url "/Jobs/JobList" || true)"
  fetch_cancel_connecting_snapshot PRE
  read_eprint_state "$CANCEL_CONNECTING_PRE_CONFIG_XML"

  if eprint_state_reported; then
    CANCEL_CONNECTING_NOT_SENT="$(reason_to_keep_web_services)"
  elif [ "$(http_status "/ePrint/ePrintConfigDyn.xml")" = "404" ]; then
    CANCEL_CONNECTING_NOT_SENT="the printer has no web services page"
  else
    CANCEL_CONNECTING_NOT_SENT="their state could not be read"
  fi
}

run_cancel_connecting() {
  local put_result response

  if [ "$CANCEL_CONNECTING_NOT_SENT" = "their state could not be read" ]; then
    repair_step_failed cancel-connecting "$CANCEL_CONNECTING_NOT_SENT"
    return 0
  elif [ -n "$CANCEL_CONNECTING_NOT_SENT" ]; then
    repair_step_skipped cancel-connecting "$CANCEL_CONNECTING_NOT_SENT"
    return 0
  elif ! may_still_repair_after_change "$(extract_processing_print_job_urls "$BEFORE_JOB_LIST_XML")"; then
    CANCEL_CONNECTING_NOT_SENT="$HOLD_BACK_REASON"
    hold_back_step cancel-connecting
    return 0
  fi

  CANCEL_CONNECTING_TIMESTAMP="$(now_stamp)"
  put_result="$(put_with_response send_eprint_disable_put "$ENDPOINT_HOST")"
  CANCEL_CONNECTING_HTTP_CODE="${put_result%%$'\t'*}"
  response="${put_result#*$'\t'}"
  check_web_services_disabled

  save_raw "52-cancel-connecting-pre-eprint-config.xml" "$CANCEL_CONNECTING_PRE_CONFIG_XML"
  save_raw "53-cancel-connecting-pre-product-status.xml" "$CANCEL_CONNECTING_PRE_STATUS_XML"
  save_raw "54-cancel-connecting-pre-subscription.xml" "$CANCEL_CONNECTING_PRE_SUBSCRIPTION_XML"
  save_raw "55-cancel-connecting-http-response.txt" "timestamp=$CANCEL_CONNECTING_TIMESTAMP
target=$ENDPOINT_HOST
http_code=$CANCEL_CONNECTING_HTTP_CODE
$response"
  save_raw "56-cancel-connecting-post-eprint-config.xml" "$CANCEL_CONNECTING_POST_CONFIG_XML"
  save_raw "57-cancel-connecting-post-product-status.xml" "$CANCEL_CONNECTING_POST_STATUS_XML"
  save_raw "58-cancel-connecting-post-subscription.xml" "$CANCEL_CONNECTING_POST_SUBSCRIPTION_XML"
}

# The printer may take a few seconds to act on the request.
check_web_services_disabled() {
  local _attempt

  for _attempt in 1 2 3; do
    sleep 3
    fetch_cancel_connecting_snapshot POST
    read_eprint_state "$CANCEL_CONNECTING_POST_CONFIG_XML"
    ! eprint_services_disabled || return 0
  done

  case "$CANCEL_CONNECTING_HTTP_CODE" in
    2[0-9][0-9]) repair_step_failed cancel-connecting "the printer accepted the request, but does not report the services as disabled" ;;
    *) repair_step_failed cancel-connecting "the printer answered $CANCEL_CONNECTING_HTTP_CODE" ;;
  esac
}

refresh_post_action_state() {
  sleep 2
  POST_ACTION_JOB_LIST_XML="$(fetch_url "/Jobs/JobList" || true)"
  POST_ACTION_STATUS_XML="$(fetch_url "/DevMgmt/ProductStatusDyn.xml" || true)"
  POST_ACTION_IPP_RAW="$(ipp_query "$ENDPOINT_HOST" get-printer-attributes)"
  POST_ACTION_JOB_LIST_SUMMARY="$(extract_hp_job_list_summary "$POST_ACTION_JOB_LIST_XML")"
  POST_ACTION_STATUS_CATEGORY="$(extract_tag_value "$POST_ACTION_STATUS_XML" "pscat:StatusCategory")"
  POST_ACTION_IPP_STATE="$(extract_ipptool_value "$POST_ACTION_IPP_RAW" "printer-state")"
  POST_ACTION_IPP_REASONS="$(extract_ipptool_value "$POST_ACTION_IPP_RAW" "printer-state-reasons")"
  POST_ACTION_IPP_QUEUED="$(extract_ipptool_value "$POST_ACTION_IPP_RAW" "queued-job-count")"
}

# The log holds device text as it came; report_clear_jobs_action makes it printable.
log_action() {
  EXPERIMENTAL_ACTION_LOG="${EXPERIMENTAL_ACTION_LOG}$1"$'\n'
}

# Fails if it stopped part way, because cancelling one job may set the next free.
cancel_processing_jobs() {
  local job_urls="$1"
  local job_url put_result last_cancelled=""

  while IFS= read -r job_url; do
    [ -n "$job_url" ] || continue
    # The URL is appended to the host, so anything but a path could change the host.
    case "$job_url" in
      [!/]*|*[!A-Za-z0-9/._-]*)
        log_action "Skipped job URL that is not a plain path on the printer: ${job_url}"
        continue
        ;;
    esac
    if [ -n "$last_cancelled" ] && ! may_still_repair_after_change "$job_urls"; then
      HOLD_BACK_REASON="stopped after asking to cancel $last_cancelled: $HOLD_BACK_REASON"
      return 1
    fi
    put_result="$(put_with_response send_hp_job_cancel_put "$ENDPOINT_HOST" "$job_url")"
    last_cancelled="$job_url"
    log_action "PUT ${job_url} -> ${put_result%%$'\t'*}"
    log_action "${put_result#*$'\t'}"
  done <<EOF
$job_urls
EOF
}

job_list_was_read() {
  case "$1" in
    *"<j:JobList"*) return 0 ;;
  esac
  return 1
}

# Prints which of JOB_URLS the job list JOB_LIST still shows as processing.
still_processing() {
  local job_list="$1"
  local job_urls="$2"

  [ -n "$job_urls" ] || return 0
  extract_processing_print_job_urls "$job_list" | grep -Fx -- "$job_urls"
}

run_clear_jobs() {
  local job_list before_urls job_urls other_jobs

  job_list="$(fetch_url "/Jobs/JobList" || true)"
  # A job that only started since the reset is the next in line, not a stuck one.
  before_urls="$(extract_processing_print_job_urls "$BEFORE_JOB_LIST_XML")"
  job_urls="$(still_processing "$job_list" "$before_urls")"
  other_jobs="$(name_other_processing_jobs "$job_list")"

  if ! job_list_was_read "$BEFORE_JOB_LIST_XML" || ! job_list_was_read "$job_list"; then
    log_action "Could not read /Jobs/JobList, so no jobs were cleared."
    repair_step_failed experimental-clear-jobs "could not read /Jobs/JobList"
  elif [ -n "$job_urls" ]; then
    log_action "Found processing jobs:"
    log_action "$job_urls"
    clear_stuck_jobs "$job_urls"
  elif [ -n "$before_urls" ]; then
    log_action "No job was left to clear after the reset."
  elif [ -n "$other_jobs" ]; then
    log_action "No processing print jobs found in /Jobs/JobList."
    repair_step_skipped experimental-clear-jobs "not a print job: $other_jobs"
  else
    log_action "No processing printer-side jobs found in /Jobs/JobList."
  fi
  [ -z "$other_jobs" ] || log_action "Left alone, not a print job: ${other_jobs}"

  save_raw "48-experimental-clear-jobs.txt" "$EXPERIMENTAL_ACTION_LOG"
  save_raw "49-post-action-jobs-joblist.xml" "$POST_ACTION_JOB_LIST_XML"
  save_raw "50-post-action-product-status.xml" "$POST_ACTION_STATUS_XML"
  save_raw "51-post-action-ipp-attributes.txt" "$POST_ACTION_IPP_RAW"
}

clear_stuck_jobs() {
  local job_urls="$1"

  # The reset may have set the job free, or its number may now be a new job's.
  if ! may_still_repair "$job_urls" || ! cancel_processing_jobs "$job_urls"; then
    log_action "Left out: ${HOLD_BACK_REASON}"
    hold_back_step experimental-clear-jobs
    return 0
  fi

  refresh_post_action_state

  if [ -n "$(still_processing "$POST_ACTION_JOB_LIST_XML" "$job_urls")" ]; then
    run_fallback_reset "$job_urls"
  fi

  if ! job_list_was_read "$POST_ACTION_JOB_LIST_XML"; then
    repair_step_failed experimental-clear-jobs "could not read /Jobs/JobList afterwards"
  elif [ -n "$(still_processing "$POST_ACTION_JOB_LIST_XML" "$job_urls")" ]; then
    repair_step_failed experimental-clear-jobs "a job is still processing"
  fi
}

# The last resort for JOB_URLS, unless it would end somebody else's job.
run_fallback_reset() {
  local result="" outcome="sent"

  if other_job_is_processing "$1"; then
    outcome="not sent, because another job is processing"
  elif ! may_still_repair "$(still_processing "$POST_ACTION_JOB_LIST_XML" "$1")"; then
    outcome="not sent, because $HOLD_BACK_REASON"
  elif ! result="$(send_soft_reset_pjl "$ENDPOINT_HOST" 2>&1)"; then
    outcome="failed"
  fi
  log_action "Fallback soft PJL reset ${outcome}"
  log_action "$result"
  [ "$outcome" != "sent" ] || refresh_post_action_state
}

# True when the last job list shows any processing job besides JOB_URLS.
other_job_is_processing() {
  [ -n "$(name_other_processing_jobs "$POST_ACTION_JOB_LIST_XML")" ] ||
    extract_processing_print_job_urls "$POST_ACTION_JOB_LIST_XML" | grep -Fqxv -- "$1"
}

same_jobs() {
  [ "$(printf '%s\n' "$1" | tr ' ' '\n' | sort)" = "$(printf '%s\n' "$2" | tr ' ' '\n' | sort)" ]
}

# With --only-if-stuck, look again and fail, with HOLD_BACK_REASON set, unless
# the same fault is still there and JOBS are still the only print jobs.
may_still_repair() {
  local jobs="$1"

  [ -n "$ONLY_IF_STUCK" ] || return 0
  look_at_printer
  HOLD_BACK_REASON=""
  case "$PRINT_ENGINE_HEALTH" in
    stuck|degraded)
      if ! job_list_was_read "$HP_JOB_LIST_XML"; then
        HOLD_BACK_REASON="the printer's job list could not be read"
      elif ! same_jobs "$HP_PRINT_JOBS" "$jobs"; then
        HOLD_BACK_REASON="the printer now has print jobs (${HP_PRINT_JOBS:-none}) that are not the jobs seen before (${jobs:-none})"
      fi
      ;;
    *) HOLD_BACK_REASON="the printer is now $PRINT_ENGINE_HEALTH: $PRINT_ENGINE_DETAIL" ;;
  esac
  [ -z "$HOLD_BACK_REASON" ]
}

# The same after a change, which may have cured the printer or ended some of JOBS.
may_still_repair_after_change() {
  [ -n "$ONLY_IF_STUCK" ] || return 0
  may_still_repair "$(still_processing "$(fetch_url "/Jobs/JobList" || true)" "$1")"
}

remember_remaining_fault() {
  case "$PRINT_ENGINE_HEALTH" in
    healthy|active) ;;
    *) STILL_WRONG=1 ;;
  esac
}

hold_back_step() {
  repair_step_skipped "$1" "$HOLD_BACK_REASON"
  remember_remaining_fault
}

# Leave every step out, and remember whether a fault remains.
hold_back() {
  local step

  for step in $REPAIR_STEPS; do
    REPAIR_SKIPPED="${REPAIR_SKIPPED}$step: $HOLD_BACK_REASON"$'\n'
  done
  CANCEL_CONNECTING_NOT_SENT="$HOLD_BACK_REASON"
  log_action "Nothing was repaired: ${HOLD_BACK_REASON}"
  remember_remaining_fault
  printable "NOTE: Nothing was repaired: $HOLD_BACK_REASON" >&2
}

run_repair_step() {
  case "$1" in
    soft-reset-pjl) run_soft_reset ;;
    cancel-connecting) run_cancel_connecting ;;
    experimental-clear-jobs) run_clear_jobs ;;
  esac
}

run_repair_recipe() {
  [ "$REPAIR_ACTION_SELECTED" -eq 1 ] || return 0
  require_endpoint_host
  read_state_before_repair

  if ! may_still_repair "${ONLY_IF_STUCK#none}"; then
    hold_back
    return 0
  fi
  # The last look is the one that counts, and it saw no other print jobs.
  [ -z "$ONLY_IF_STUCK" ] || BEFORE_JOB_LIST_XML="$HP_JOB_LIST_XML"

  for REPAIR_STEP in $REPAIR_STEPS; do
    run_repair_step "$REPAIR_STEP"
    REPAIR_STEPS_FINISHED="${REPAIR_STEPS_FINISHED} $REPAIR_STEP"
  done
  REPAIR_STEP=""
}

# Say how far an interrupted repair got.
report_interrupted_repair() {
  local step result finished="" remaining=""

  [ "$REPAIR_ACTION_SELECTED" -eq 1 ] || return 0
  if [ -z "$REPAIR_STEP$REPAIR_STEPS_FINISHED" ]; then
    note "Repair interrupted before the first step. Nothing was changed."
    return 0
  fi

  for step in $REPAIR_STEPS; do
    case " $REPAIR_STEPS_FINISHED " in
      *" $step "*) result="$(repair_step_result "$step")"; finished="${finished:+$finished, }$step$result" ;;
      *) [ "$step" = "$REPAIR_STEP" ] || remaining="${remaining:+$remaining, }$step" ;;
    esac
  done
  if [ -z "$REPAIR_STEP" ]; then
    note "Interrupted after the last repair step. Done: $finished."
  else
    note "Repair interrupted. Done: ${finished:-none}. Stopped during $REPAIR_STEP, which may or may not have taken effect. Not done: ${remaining:-none}."
  fi
}

# Prints " (failed)" or " (left out)" for a finished step that did not happen.
repair_step_result() {
  if [ -n "$(skip_reason "$1")" ]; then
    printf ' (left out)'
  elif printf '%s' "$REPAIR_FAILURES" | grep -Fqx -- "$1"; then
    printf ' (failed)'
  fi
}

# ---- collection ----

can_query_ipp() {
  [ -n "$ENDPOINT_HOST" ] && have ipptool
}

collect_ipp_jobs() {
  IPP_JOBS_RAW=""
  if can_query_ipp; then
    IPP_JOBS_RAW="$(ipp_query "$ENDPOINT_HOST" get-jobs)"
  fi
  IPP_JOBS_SUMMARY="$(extract_jobs_summary "$IPP_JOBS_RAW")"
  # Not the summary: a job's name is on the same line there, and can hold any text.
  IPP_PROCESSING_JOB_COUNT="$(count_matching_lines "$IPP_JOBS_RAW" "^[[:space:]]*job-state [(]enum[)] = processing")"
}

collect_ipp_attributes() {
  IPP_RAW=""
  if can_query_ipp; then
    IPP_RAW="$(ipp_query "$ENDPOINT_HOST" get-printer-attributes)"
  fi
  extract_ipp_fields "$IPP_RAW"
}

collect_ipp_state() {
  collect_ipp_attributes
  collect_ipp_jobs
  save_ipp_captures
}

save_ipp_captures() {
  if can_query_ipp; then
    save_raw "10-ipp-attributes.txt" "$IPP_RAW"
    save_raw "11-ipp-jobs.txt" "$IPP_JOBS_RAW"
  fi
}

# Derive every HP field from whichever *_XML variables are populated.
parse_hp_state() {
  extract_fields "$HP_FIELDS"
  DISCOVERY_ENDPOINTS="$(extract_discovery_endpoints "${DISCOVERY_XML:-}")"
  PRODUCT_LOG_EVENTS="$(extract_product_log_events "$PRODUCT_LOGS_XML")"
  PRODUCT_ERROR_LOG="$(extract_product_error_log "$PRODUCT_LOGS_XML")"
  CONSUMABLE_SUMMARY="$(extract_consumable_summary "$CONSUMABLE_XML")"
  SUBSCRIPTION_CONSUMABLE_COUNT="$(count_matching_lines "$CONSUMABLE_XML" "<dd:IsSubscription>true</dd:IsSubscription>")"
  EPRINT_CONNECTION_REASON="$(printf '%s\n' "${EPRINT_CONNECTION_REASON_XML:-}" | tr -d '[:space:]')"
  EVENT_TABLE_SUMMARY="$(extract_event_table_summary "${EVENT_TABLE_XML:-}")"
  HP_JOB_LIST_SUMMARY="$(extract_hp_job_list_summary "$HP_JOB_LIST_XML")"
  HP_PROCESSING_JOB_COUNT="$(count_matching_lines "$HP_JOB_LIST_SUMMARY" " category=Print state=Processing ")"
  HP_PRINT_JOBS="$(extract_processing_print_job_urls "$HP_JOB_LIST_XML" | tr '\n' ' ')"
  HP_PRINT_JOBS="${HP_PRINT_JOBS% }"
  HP_OTHER_JOBS="$(name_other_processing_jobs "$HP_JOB_LIST_XML")"
}

collect_hp_state() {
  fetch_endpoints "$1"
  parse_hp_state
}

collect_snmp_state() {
  SNMP_STATUS_RAW=""
  SNMP_SUPPLIES_RAW=""

  if [ -n "$RESOLVED_IP" ] && have snmpget; then
    SNMP_STATUS_RAW="$(snmpget -v1 -c "$COMMUNITY" "$RESOLVED_IP" 1.3.6.1.2.1.25.3.5.1.1.1 1.3.6.1.2.1.25.3.5.1.2.1 2>&1 || true)"
    save_raw "30-snmp-status.txt" "$SNMP_STATUS_RAW"
  fi

  if [ -n "$RESOLVED_IP" ] && have snmpwalk; then
    SNMP_SUPPLIES_RAW="$(snmpwalk -v1 -c "$COMMUNITY" "$RESOLVED_IP" 1.3.6.1.2.1.43.11.1.1 2>&1 || true)"
    save_raw "31-snmp-supplies.txt" "$SNMP_SUPPLIES_RAW"
  fi

  SNMP_SUPPLIES_SUMMARY="$(extract_snmp_supplies_summary "$SNMP_SUPPLIES_RAW")"
}

# Read and classify the printer. IPP comes last: it shows a job soonest.
look_at_printer() {
  clear_endpoint_variables "$HP_REPORT_ENDPOINTS"
  collect_hp_state "$HP_PLAIN_ENDPOINTS"
  collect_ipp_attributes
  collect_ipp_jobs
  classify_health
}

# ---- health classification ----

# The reasons are a comma-separated list when there are several.
spool_is_full() {
  case "$IPP_STATE_REASONS" in
    *spool-area-full*) return 0 ;;
  esac
  return 1
}

# get-jobs answers with no jobs and does not answer look alike without this.
ipp_jobs_were_read() {
  case "$IPP_JOBS_RAW" in
    *"status-code = successful-ok"*) return 0 ;;
  esac
  return 1
}

# A printer without the page says so with a redirect or a 4xx. After any other
# answer, or none, it may hold jobs that were not seen.
job_list_is_unknown() {
  ! job_list_was_read "$HP_JOB_LIST_XML" || return 1
  [ -n "$ENDPOINT_HOST" ] || return 0
  case "$(http_status "/Jobs/JobList")" in
    [34][0-9][0-9]) return 1 ;;
  esac
}

# HP still holds a print job that IPP, itself idle, says is over.
hp_job_left_behind() {
  [ "$HP_PROCESSING_JOB_COUNT" -gt 0 ] && [ "$IPP_STATE" = "idle" ]
}

ipp_is_printing() {
  [ "$IPP_STATE" = "processing" ] || [ "$IPP_PROCESSING_JOB_COUNT" -gt 0 ]
}

# One look cannot tell a job left behind from one that just started or ended,
# so wait and read both job lists again.
recheck_job_left_behind() {
  local first_jobs="$HP_PRINT_JOBS"

  HP_JOBS_CHANGED=0
  hp_job_left_behind && ! ipp_is_printing || return 0
  sleep "$STUCK_RECHECK_SECONDS" || die "HP_STUCK_RECHECK_SECONDS is not a number of seconds: $STUCK_RECHECK_SECONDS"
  HP_JOB_LIST_XML="$(fetch_url "/Jobs/JobList" || true)"
  parse_hp_state
  collect_ipp_attributes
  collect_ipp_jobs
  same_jobs "$HP_PRINT_JOBS" "$first_jobs" || HP_JOBS_CHANGED=1
}

# Prints what a person must do at the printer before it can print, or nothing.
# Reasons ending in -warning or -report do not stop a printer by themselves.
printer_needs() {
  local reason need=""

  while IFS= read -r reason; do
    [ "$IPP_STATE" = "stopped" ] || case "$reason" in *-warning|*-report) continue ;; esac
    need="$(need_for_reason "$reason")"
    [ -z "$need" ] || break
  done <<EOF
$(printf '%s\n' "$IPP_STATE_REASONS" | tr ',' '\n')
EOF

  if [ -z "$need" ] && [ "$IPP_STATE" = "stopped" ]; then
    need="check its display"
  fi
  [ -z "$need" ] || printf '%s (IPP state %s, reasons: %s)' "$need" "${IPP_STATE:-unknown}" "${IPP_STATE_REASONS:-none}"
}

# The printer-state-reasons of RFC 8011 that wait for a person.
need_for_reason() {
  case "$1" in
    media-empty*|media-needed*) printf 'load paper' ;;
    media-jam*) printf 'clear the paper jam' ;;
    cover-open*|door-open*|interlock-open*) printf 'close the cover' ;;
    input-tray-missing*|output-tray-missing*) printf 'put the paper tray back' ;;
    output-area-full*) printf 'empty the output tray' ;;
    marker-supply-empty*|toner-empty*) printf 'replace the empty ink or toner' ;;
    marker-waste-full*) printf 'replace the full waste ink or toner container' ;;
    paused*) printf 'resume it at its control panel' ;;
  esac
}

# Prints what the printer is busy with, or nothing.
printer_activity() {
  if ipp_is_printing; then
    printf 'IPP says a job is printing'
  elif [ -n "$HP_OTHER_JOBS" ]; then
    printf 'it is busy with a job that is not a print job: %s' "$HP_OTHER_JOBS"
  elif [ "$HP_PROCESSING_JOB_COUNT" -gt 0 ] && [ "$IPP_STATE" != "idle" ]; then
    printf 'it holds a print job, and IPP does not say whether it is printing'
  elif [ "$HP_PROCESSING_JOB_COUNT" -gt 0 ] && [ "$HP_JOBS_CHANGED" -eq 1 ]; then
    printf 'its print jobs are moving on'
  fi
}

set_print_engine_health() {
  PRINT_ENGINE_HEALTH="$1"
  PRINT_ENGINE_DETAIL="$2"
}

# "stuck" and "degraded" make lucky.sh repair, so anything that shows a working
# printer, or one waiting for a person, comes first.
classify_print_engine_health() {
  local needs activity

  needs="$(printer_needs)"
  activity="$(printer_activity)"
  if [ -n "$needs" ]; then
    set_print_engine_health needs-attention "$needs"
  elif [ -n "$activity" ]; then
    set_print_engine_health active "$activity"
  elif spool_is_full; then
    set_fault_if_known_free stuck "printer reports spool-area-full-report"
  elif hp_job_left_behind; then
    set_fault_if_known_free stuck "internal printer job is still processing"
  elif status_is_busy; then
    set_print_engine_health active "printer status is ${STATUS_CATEGORY}"
  elif [ -n "$PRODUCT_ERROR_LOG" ]; then
    # The log may be old.
    set_fault_if_known_free degraded "hidden HP error log is non-empty"
  elif [ -z "$STATUS_CATEGORY" ] && [ -z "$IPP_STATE" ]; then
    set_print_engine_health unknown "printer status could not be observed"
  elif job_list_is_unknown; then
    set_print_engine_health unknown "could not read the printer's job list"
  else
    set_print_engine_health healthy "printer reports ready/idle"
  fi
}

# A fault counts only when IPP answered and listed no job that is printing.
set_fault_if_known_free() {
  if [ -n "$IPP_STATE" ] && ipp_jobs_were_read; then
    set_print_engine_health "$1" "$2"
  else
    set_print_engine_health unknown "$2, but could not tell whether a job is printing"
  fi
}

status_is_busy() {
  case "$STATUS_CATEGORY" in
    ""|ready|inPowerSave) return 1 ;;
  esac
}

# A service an unregistered printer does not report counts as off.
eprint_services_disabled() {
  [ "$EPRINT_REGISTRATION_STATE" = "unregistered" ] &&
    printf '%s\n' "$EPRINT_EMAIL_SERVICE:$EPRINT_SIP_SERVICE:$EPRINT_MOBILE_APPS_SERVICE" \
      | grep -Eqx '(disabled)?:(disabled)?:(disabled)?'
}

eprint_fully_connected() {
  [ "$EPRINT_REGISTRATION_STATE:$EPRINT_XMPP_STATE:$EPRINT_SIGNALING_STATE" = "registered:connected:connected" ]
}

# False when a value is missing, or is neither connected nor disconnected.
eprint_state_is_clear() {
  printf '%s' "$EPRINT_REGISTRATION_STATE:$EPRINT_XMPP_STATE:$EPRINT_SIGNALING_STATE" \
    | grep -Eqx '(un)?registered:(dis)?connected:(dis)?connected'
}

eprint_state_reported() {
  [ -n "$EPRINT_REGISTRATION_STATE$EPRINT_XMPP_STATE$EPRINT_SIGNALING_STATE" ]
}

classify_cloud_health() {
  if eprint_services_disabled; then
    CLOUD_HEALTH="disabled"
    CLOUD_DETAIL="HP web services are intentionally disabled"
    if [ "$SUBSCRIPTION_CONSUMABLE_COUNT" -gt 0 ]; then
      CLOUD_DETAIL="$CLOUD_DETAIL while subscription cartridges remain installed"
    fi
  elif [ "$SUBSCRIPTION_CONSUMABLE_COUNT" -gt 0 ] && eprint_fully_connected; then
    CLOUD_HEALTH="healthy"
    CLOUD_DETAIL="Instant Ink cloud path is fully connected"
  elif [ "$SUBSCRIPTION_CONSUMABLE_COUNT" -gt 0 ] && ! eprint_state_is_clear; then
    CLOUD_HEALTH="unknown"
    CLOUD_DETAIL="subscription cartridges installed, but the printer does not clearly report its cloud connection"
  elif [ "$SUBSCRIPTION_CONSUMABLE_COUNT" -gt 0 ]; then
    CLOUD_HEALTH="degraded"
    CLOUD_DETAIL="subscription cartridges installed, but HP cloud signaling is not fully connected"
  elif eprint_state_reported; then
    CLOUD_HEALTH="not-in-use"
    CLOUD_DETAIL="no subscription cartridges detected"
  else
    CLOUD_HEALTH="unknown"
    CLOUD_DETAIL="cloud state not available"
  fi
}

classify_mac_queue_health() {
  case "$QUEUE_STATUS_LINE" in
    "")
      MAC_QUEUE_HEALTH="unknown"
      MAC_QUEUE_DETAIL="CUPS has no status for this queue"
      ;;
    *" disabled since "*)
      MAC_QUEUE_HEALTH="degraded"
      MAC_QUEUE_DETAIL="CUPS queue is disabled"
      ;;
    *" is holding new jobs."*)
      MAC_QUEUE_HEALTH="held"
      MAC_QUEUE_DETAIL="CUPS queue is holding new jobs"
      ;;
    *"now printing"*)
      MAC_QUEUE_HEALTH="active"
      MAC_QUEUE_DETAIL="CUPS queue currently has an active job"
      ;;
    *)
      MAC_QUEUE_HEALTH="healthy"
      MAC_QUEUE_DETAIL="CUPS queue is enabled and idle"
      ;;
  esac
}

classify_health() {
  recheck_job_left_behind
  classify_print_engine_health
  classify_cloud_health
  classify_mac_queue_health
}

# ---- plain output ----

plain_value() {
  printf '%s' "$1" | strip_controls | tr '\n' ' ' | sed 's/  */ /g; s/^ //; s/ $//'
}

plain_kv() {
  printf '%s=%s\n' "$1" "$(plain_value "$2")"
}

emit_plain_repair_actions() {
  local step

  if [ "$SEND_SOFT_RESET_PJL" -eq 1 ] && [ -z "$(skip_reason soft-reset-pjl)" ]; then
    plain_kv repair_action soft-reset-pjl
  fi

  if [ "$EXPERIMENTAL_CLEAR_JOBS" -eq 1 ] && [ -z "$(skip_reason experimental-clear-jobs)" ]; then
    emit_plain_clear_jobs
  fi

  if [ -n "$CANCEL_CONNECTING_TIMESTAMP" ]; then
    emit_plain_cancel_connecting
  fi

  while IFS= read -r step; do
    [ -n "$step" ] || continue
    plain_kv repair_skipped "${step%%:*}"
    plain_kv repair_skipped_reason "$step"
  done <<EOF
$REPAIR_SKIPPED
EOF

  while IFS= read -r step; do
    [ -z "$step" ] || plain_kv repair_failed "$step"
  done <<EOF
$REPAIR_FAILURES
EOF
}

emit_plain_clear_jobs() {
  plain_kv repair_action experimental-clear-jobs
  plain_kv experimental_clear_jobs_post_action_status_category "${POST_ACTION_STATUS_CATEGORY:-unknown}"
  plain_kv experimental_clear_jobs_post_action_printer_state "${POST_ACTION_IPP_STATE:-unknown}"
  plain_kv experimental_clear_jobs_post_action_printer_state_reasons "${POST_ACTION_IPP_REASONS:-unknown}"
  plain_kv experimental_clear_jobs_post_action_queued_job_count "${POST_ACTION_IPP_QUEUED:-unknown}"
  if [ -n "$POST_ACTION_JOB_LIST_SUMMARY" ]; then
    plain_kv experimental_clear_jobs_post_action_joblist_summary "$POST_ACTION_JOB_LIST_SUMMARY"
  fi
}

emit_plain_cancel_connecting() {
  plain_kv repair_action cancel-connecting
  plain_kv cancel_connecting_http_code "${CANCEL_CONNECTING_HTTP_CODE:-unknown}"
  plain_kv pre_action_product_status_category "$(extract_tag_value "$CANCEL_CONNECTING_PRE_STATUS_XML" "pscat:StatusCategory")"
  plain_kv post_action_product_status_category "$(extract_tag_value "$CANCEL_CONNECTING_POST_STATUS_XML" "pscat:StatusCategory")"
  plain_kv pre_action_eprint_registration_state "$(extract_tag_value "$CANCEL_CONNECTING_PRE_CONFIG_XML" "ep:RegistrationState")"
  plain_kv post_action_eprint_registration_state "$(extract_tag_value "$CANCEL_CONNECTING_POST_CONFIG_XML" "ep:RegistrationState")"
  plain_kv pre_action_consumable_subscription_status "$(extract_tag_value "$CANCEL_CONNECTING_PRE_SUBSCRIPTION_XML" "cs:Status")"
  plain_kv post_action_consumable_subscription_status "$(extract_tag_value "$CANCEL_CONNECTING_POST_SUBSCRIPTION_XML" "cs:Status")"
}

emit_plain_summary() {
  plain_kv command "$COMMAND"
  plain_kv queue "${QUEUE:-unknown}"
  plain_kv host "${HOST:-unknown}"
  plain_kv ipv4 "${RESOLVED_IP:-unknown}"
  plain_kv print_engine_health "$PRINT_ENGINE_HEALTH"
  plain_kv print_engine_detail "$PRINT_ENGINE_DETAIL"
  [ -z "$HP_PRINT_JOBS" ] || plain_kv processing_print_jobs "$HP_PRINT_JOBS"
  plain_kv cloud_health "$CLOUD_HEALTH"
  plain_kv mac_queue_health "$MAC_QUEUE_HEALTH"
  plain_kv status_category "${STATUS_CATEGORY:-unknown}"
  plain_kv product_error_log "${PRODUCT_ERROR_LOG:-empty}"
  plain_kv mispick_events "${MISPICK_EVENTS:-unknown}"
  plain_kv eprint_registration_state "${EPRINT_REGISTRATION_STATE:-unknown}"
  plain_kv eprint_signaling_state "${EPRINT_SIGNALING_STATE:-unknown}"
  emit_plain_repair_actions
}

run_plain_report() {
  look_at_printer
  save_ipp_captures
  emit_plain_summary
}

# ---- prose report ----

report_quick_summary() {
  section "Quick Summary"
  note "Queue: ${QUEUE:-unknown}"
  note "Description: ${PRINTER_DESCRIPTION:-unknown}"
  note "Device URI: ${DEVICE_URI:-unknown}"
  note "Bonjour service: ${SERVICE_NAME:-unknown}"
  note "Host: ${HOST:-unknown}"
  note "IPv4: ${RESOLVED_IP:-unknown}"
  if [ "$SAVE_RAW" -eq 1 ]; then
    note "Raw output directory: $OUTPUT_DIR"
  fi
  if [ -n "$(skip_reason soft-reset-pjl)" ]; then
    note "Soft PJL reset left out: $(skip_reason soft-reset-pjl)"
  elif [ "$SEND_SOFT_RESET_PJL" -eq 1 ]; then
    note "Soft PJL reset sent: ${RESET_TIMESTAMP:-no, the connection failed}"
    note "Soft PJL reset target: ${ENDPOINT_HOST:-unknown}"
  fi
  if [ -n "$CANCEL_CONNECTING_NOT_SENT" ]; then
    note "HP web services left alone: $CANCEL_CONNECTING_NOT_SENT"
  elif [ "$CANCEL_CONNECTING" -eq 1 ]; then
    note "Cancel connecting action sent: ${CANCEL_CONNECTING_TIMESTAMP:-unknown}"
    note "Cancel connecting target: ${ENDPOINT_HOST:-unknown}"
    note "Cancel connecting HTTP code: ${CANCEL_CONNECTING_HTTP_CODE:-unknown}"
  fi
}

report_cups_jobs() {
  section "CUPS"
  printable "$CUPS_OVERVIEW"
  printf '\n'
  printable "$QUEUE_DETAIL"
  printf '\n'
  note_block "Recent jobs (last 24 hours)" "$RECENT_JOBS" "none found"

  printf '\n'
  if [ -n "$OLDER_JOBS" ]; then
    note "Older jobs (latest 10 before the last 24 hours):"
    printable "$OLDER_JOBS"
  fi
}

cups_error_log_path() {
  local path="${CUPS_ERROR_LOG_PATH:-}"
  local candidate

  if [ -n "$path" ]; then
    [ -r "$path" ] && { printf '%s' "$path"; return 0; }
    warn "CUPS_ERROR_LOG_PATH is set but not readable: $path"
  fi

  for candidate in /var/log/cups/error_log /private/var/log/cups/error_log; do
    [ -r "$candidate" ] && { printf '%s' "$candidate"; return 0; }
  done
}

report_cups_errors() {
  local log_path all_errors="" recent_errors="" older_errors=""

  log_path="$(cups_error_log_path)"
  if [ -n "$log_path" ]; then
    all_errors="$(tail -n 200 "$log_path" 2>/dev/null | grep -E '^[EW]' || true)"
    recent_errors="$(filter_lines_by_age log recent 24 "$all_errors")"
    older_errors="$(filter_lines_by_age log older 24 "$all_errors")"
    save_raw "06-cups-errors.txt" "$recent_errors"
    save_raw "06-cups-errors-all.txt" "$all_errors"
  fi

  printf '\n'
  note_block "Recent CUPS errors/warnings (last 24 hours)" "$recent_errors" "none found"

  printf '\n'
  if [ -n "$older_errors" ]; then
    note "Older CUPS errors/warnings (before the last 24 hours):"
    printable "$older_errors"
  fi
}

report_ipp() {
  section "IPP"
  if [ -z "$IPP_RAW" ]; then
    warn "IPP query did not return data"
    return 0
  fi

  note "printer-state: ${IPP_STATE:-unknown}"
  note "printer-state-reasons: ${IPP_STATE_REASONS:-unknown}"
  note "printer-is-accepting-jobs: ${IPP_ACCEPTING:-unknown}"
  note "queued-job-count: ${IPP_QUEUED:-unknown}"
  note "printer-up-time (seconds): ${IPP_UPTIME:-unknown}"
  note "printer-alert-description: ${IPP_ALERT_DESCRIPTION:-unknown}"
  note "printer-alert: ${IPP_ALERT:-unknown}"
  note "marker-names: ${IPP_MARKER_NAMES:-unknown}"
  note "marker-levels: ${IPP_MARKER_LEVELS:-unknown}"
  if [ -n "$IPP_JOBS_SUMMARY" ]; then
    note "IPP jobs:"
    printable "$IPP_JOBS_SUMMARY"
  fi
}

report_hp_status_and_logs() {
  if [ -n "$DISCOVERY_ENDPOINTS" ]; then
    note "DiscoveryTree DevMgmt endpoints:"
    printable "$DISCOVERY_ENDPOINTS"
  else
    warn "DiscoveryTree.xml did not return endpoints"
  fi

  printf '\n'
  if [ -n "$STATUS_CATEGORY$STATUS_STRING_ID" ]; then
    note "ProductStatusDyn status-category: ${STATUS_CATEGORY:-unknown}"
    note "ProductStatusDyn string-id: ${STATUS_STRING_ID:-unknown}"
  else
    warn "ProductStatusDyn.xml did not return a status summary"
  fi

  printf '\n'
  note_block "ProductLogsDyn event codes" "$PRODUCT_LOG_EVENTS" "none returned"

  printf '\n'
  note_block "ProductLogsDyn hidden error log" "$PRODUCT_ERROR_LOG" "empty"
}

report_hp_usage_and_consumables() {
  printf '\n'
  if [ -n "$TOTAL_IMPRESSIONS$JAM_EVENTS$MISPICK_EVENTS" ]; then
    note "ProductUsageDyn total-impressions: ${TOTAL_IMPRESSIONS:-unknown}"
    note "ProductUsageDyn duplex-sheets: ${DUPLEX_SHEETS:-unknown}"
    note "ProductUsageDyn jam-events: ${JAM_EVENTS:-unknown}"
    note "ProductUsageDyn mispick-events: ${MISPICK_EVENTS:-unknown}"
    note "ProductUsageDyn wireless-network-impressions: ${WIRELESS_IMPRESSIONS:-unknown}"
  else
    warn "ProductUsageDyn.xml did not return usage counters"
  fi

  printf '\n'
  if [ -n "$CONSUMABLE_SUMMARY" ]; then
    note "ConsumableConfigDyn summary:"
    printable "$CONSUMABLE_SUMMARY"
    note "Consumable subscription-level: ${SUBSCRIPTION_LEVEL:-unknown}"
    note "Consumables marked as subscription cartridges: ${SUBSCRIPTION_CONSUMABLE_COUNT}"
  else
    warn "ConsumableConfigDyn.xml did not return consumable data"
  fi
}

report_hp_firmware() {
  section "HP Services"
  if [ -n "$FIRMWARE_REVISION$SERVICE_ID" ]; then
    note "ProductConfigDyn firmware-revision: ${FIRMWARE_REVISION:-unknown}"
    note "ProductConfigDyn firmware-date: ${FIRMWARE_DATE:-unknown}"
    note "ProductConfigDyn service-id: ${SERVICE_ID:-unknown}"
    note "ProductConfigDyn device-timestamp: ${DEVICE_TIMESTAMP:-unknown}"
    note "ProductConfigDyn power-save: ${POWER_SAVE_MODE:-unknown}"
    note "ProductStatusDyn alert-table-modification-number: ${STATUS_MODIFICATION_NUMBER:-unknown}"
  else
    warn "ProductConfigDyn.xml did not return support identifiers"
  fi

  printf '\n'
  if [ -n "$FW_STATUS$FW_AUTO_CHECK$FW_AUTO_UPDATE" ]; then
    note "FirmwareUpdate state: ${FW_STATUS:-unknown}"
    note "FirmwareUpdate automatic-check: ${FW_AUTO_CHECK:-unknown}"
    note "FirmwareUpdate automatic-update: ${FW_AUTO_UPDATE:-unknown}"
  else
    note "FirmwareUpdate endpoints did not return data"
  fi
}

report_hp_eprint() {
  printf '\n'
  if ! eprint_state_reported; then
    note "ePrint endpoints did not return connection data"
    return 0
  fi

  note "ePrint email-service: ${EPRINT_EMAIL_SERVICE:-unknown}"
  note "ePrint sip-service: ${EPRINT_SIP_SERVICE:-unknown}"
  note "ePrint mobile-apps-service: ${EPRINT_MOBILE_APPS_SERVICE:-unknown}"
  note "ePrint registration-state: ${EPRINT_REGISTRATION_STATE:-unknown}"
  note "ePrint xmpp-connection-state: ${EPRINT_XMPP_STATE:-unknown}"
  note "ePrint signaling-connection-state: ${EPRINT_SIGNALING_STATE:-unknown}"
  note "ePrint claim-status: ${EPRINT_CLAIM_STATE:-unknown}"
  note "ePrint connection-state-reason: ${EPRINT_CONNECTION_REASON:-none returned}"
}

report_hp_subscription_and_events() {
  printf '\n'
  if [ -n "$CONSUMABLE_SUBSCRIPTION_STATUS" ]; then
    note "ConsumableSubscription status: ${CONSUMABLE_SUBSCRIPTION_STATUS}"
    note "ConsumableSubscription last-received-date: ${CONSUMABLE_SUBSCRIPTION_LAST_RECEIVED:-unknown}"
    note "ConsumableSubscription last-connection-date: ${CONSUMABLE_SUBSCRIPTION_LAST_CONNECTED:-unknown}"
  else
    note "ConsumableSubscription endpoints did not return subscription data"
  fi

  printf '\n'
  note_block "EventMgmt event table" "$EVENT_TABLE_SUMMARY" "none returned"

  printf '\n'
  if [ -n "$HP_JOB_LIST_SUMMARY" ]; then
    note "Jobs/JobList summary:"
    printable "$HP_JOB_LIST_SUMMARY"
  fi

  printf '\n'
  if [ -n "$DNS_SD_DOMAIN$PROXY_PORT" ]; then
    note "NetApps domain-name: ${DNS_SD_DOMAIN:-unknown}"
    note "NetApps proxy-uri: ${PROXY_URI:-none}"
    note "NetApps proxy-port: ${PROXY_PORT:-0}"
    note "Security failsafe-state: ${FAILSAFE_STATE:-unknown}"
  fi
}

report_hp() {
  section "HP Embedded Web Server"
  report_hp_status_and_logs
  report_hp_usage_and_consumables
  report_hp_firmware
  report_hp_eprint
  report_hp_subscription_and_events
}

report_health_summary() {
  section "Health Summary"
  note "Print engine: ${PRINT_ENGINE_HEALTH} (${PRINT_ENGINE_DETAIL})"
  note "Cloud/Instant Ink: ${CLOUD_HEALTH} (${CLOUD_DETAIL})"
  note "Mac queue: ${MAC_QUEUE_HEALTH} (${MAC_QUEUE_DETAIL})"
}

report_snmp() {
  section "SNMP"
  if [ -n "$SNMP_STATUS_RAW" ]; then
    printable "$SNMP_STATUS_RAW"
  else
    note "SNMP status query: unavailable or no IPv4 address resolved"
  fi

  printf '\n'
  note_block "SNMP supply summary" "$SNMP_SUPPLIES_SUMMARY" "unavailable"
}

# True when VALUE is a number greater than LIMIT (non-numbers are false).
number_above() {
  [ -n "$1" ] && [ "$1" -gt "$2" ] 2>/dev/null
}

set_and_not() {
  [ -n "$1" ] && [ "$1" != "$2" ]
}

report_device_interpretation() {
  if [ -n "$PRODUCT_ERROR_LOG" ]; then
    note "Hidden HP errors were found in ProductLogsDyn.xml."
  fi
  if set_and_not "$IPP_STATE_REASONS" none; then
    note "IPP is reporting an active printer-state-reasons value: $IPP_STATE_REASONS"
  fi
  if set_and_not "$STATUS_CATEGORY" ready; then
    note "HP ProductStatusDyn is not reporting ready: $STATUS_CATEGORY"
  fi
  if [ -n "$IPP_UPTIME" ] && [ "$IPP_UPTIME" -lt 900 ] 2>/dev/null; then
    note "The printer uptime is only ${IPP_UPTIME}s, which suggests a recent reboot."
  fi
  if number_above "$MISPICK_EVENTS" 0; then
    note "The printer has a lifetime history of ${MISPICK_EVENTS} paper mispick events."
  fi
  if number_above "$STATUS_MODIFICATION_NUMBER" 0; then
    note "ProductStatusDyn reports alert-table changes with modification number ${STATUS_MODIFICATION_NUMBER}."
  fi
  if set_and_not "$FW_STATUS" idle; then
    note "FirmwareUpdate is not idle: ${FW_STATUS}."
  fi
}

report_cloud_interpretation() {
  if [ "$CLOUD_HEALTH" = "disabled" ]; then
    note "HP web services are intentionally disabled, so HP Connected/Instant Ink panel prompts should stay cleared."
    return 0
  fi

  if set_and_not "$EPRINT_SIGNALING_STATE" connected; then
    note "ePrint signaling is not connected: ${EPRINT_SIGNALING_STATE}."
    if [ "$SUBSCRIPTION_CONSUMABLE_COUNT" -gt 0 ]; then
      note "Instant Ink subscription cartridges are installed, but HP cloud signaling is not fully connected."
    fi
  fi
}

report_job_interpretation() {
  if [ -n "$EVENT_TABLE_SUMMARY" ]; then
    note "EventMgmt shows the most recent device-side event categories above."
  fi
  if [ "$IPP_PROCESSING_JOB_COUNT" -gt 0 ] && [ "$HP_PROCESSING_JOB_COUNT" -gt 0 ] && spool_is_full; then
    note "The printer is still holding at least one print job open internally while reporting spool-area-full-report."
  fi
  if [ "$IPP_PROCESSING_JOB_COUNT" -gt 0 ] && printf '%s\n' "$QUEUE_DETAIL" | grep -q 'Finished page'; then
    note "CUPS reports a page finished, but the printer still has the job open as processing."
  fi
  if [ "$IPP_STATE_REASONS:$STATUS_CATEGORY" = "none:ready" ]; then
    note "There is no active printer-side fault being reported through CUPS, IPP, or ProductStatusDyn right now."
  fi
}

report_interpretation() {
  section "Interpretation"
  report_device_interpretation
  report_cloud_interpretation
  report_job_interpretation
  note "If print jobs still sit in 'printing' for a long time while the checks above remain healthy, the next suspects are network delivery, Bonjour name resolution, or the printer taking a long time to rasterize a specific job."
}

report_clear_jobs_action() {
  section "Experimental Actions"
  printf '%s' "$EXPERIMENTAL_ACTION_LOG" | strip_controls
  if [ -z "$POST_ACTION_JOB_LIST_SUMMARY$POST_ACTION_STATUS_CATEGORY$POST_ACTION_IPP_STATE" ]; then
    return 0
  fi

  note "Post-action printer-state: ${POST_ACTION_IPP_STATE:-unknown}"
  note "Post-action printer-state-reasons: ${POST_ACTION_IPP_REASONS:-unknown}"
  note "Post-action queued-job-count: ${POST_ACTION_IPP_QUEUED:-unknown}"
  note "Post-action ProductStatusDyn status-category: ${POST_ACTION_STATUS_CATEGORY:-unknown}"
  if [ -n "$POST_ACTION_JOB_LIST_SUMMARY" ]; then
    note "Post-action Jobs/JobList summary:"
    printable "$POST_ACTION_JOB_LIST_SUMMARY"
  fi
}

report_cancel_connecting_action() {
  section "Web Services Action"
  if [ -n "$CANCEL_CONNECTING_NOT_SENT" ]; then
    note "HP web services left alone: $CANCEL_CONNECTING_NOT_SENT"
    return 0
  fi
  note "PUT /ePrint/ePrintConfigDyn.xml -> ${CANCEL_CONNECTING_HTTP_CODE:-unknown}"
  note "Pre-action ProductStatusDyn status-category: $(extract_tag_value "$CANCEL_CONNECTING_PRE_STATUS_XML" "pscat:StatusCategory")"
  note "Post-action ProductStatusDyn status-category: $(extract_tag_value "$CANCEL_CONNECTING_POST_STATUS_XML" "pscat:StatusCategory")"
  note "Pre-action ePrint registration-state: $(extract_tag_value "$CANCEL_CONNECTING_PRE_CONFIG_XML" "ep:RegistrationState")"
  note "Post-action ePrint registration-state: $(extract_tag_value "$CANCEL_CONNECTING_POST_CONFIG_XML" "ep:RegistrationState")"
  note "Pre-action ConsumableSubscription status: $(extract_tag_value "$CANCEL_CONNECTING_PRE_SUBSCRIPTION_XML" "cs:Status")"
  note "Post-action ConsumableSubscription status: $(extract_tag_value "$CANCEL_CONNECTING_POST_SUBSCRIPTION_XML" "cs:Status")"
}

report_repair_actions() {
  [ "$EXPERIMENTAL_CLEAR_JOBS" -eq 0 ] || report_clear_jobs_action
  [ "$CANCEL_CONNECTING" -eq 0 ] || report_cancel_connecting_action
}

# ---- during-printing monitor ----

monitor_sample_dir() {
  local sample_index="$1"
  local dir

  [ "$SAVE_RAW" -eq 1 ] || return 0
  dir="$OUTPUT_DIR/monitor/$(printf '%03d' "$sample_index")-$(date +%Y%m%d-%H%M%S)"
  mkdir -p "$dir"
  printf '%s' "$dir"
}

collect_monitor_sample() {
  SAMPLE_CUPS_STATUS="$(lpstat -l -p "$QUEUE" 2>/dev/null || true)"
  SAMPLE_ACTIVE_JOBS="$(lpstat -W not-completed -o "$QUEUE" 2>/dev/null || true)"
  SAMPLE_IPP_ATTRS=""
  SAMPLE_IPP_JOBS=""
  if can_query_ipp; then
    SAMPLE_IPP_ATTRS="$(ipp_query "$ENDPOINT_HOST" get-printer-attributes)"
    SAMPLE_IPP_JOBS="$(ipp_query "$ENDPOINT_HOST" get-jobs)"
  fi
  fetch_endpoints "
SAMPLE_HP_STATUS_XML|/DevMgmt/ProductStatusDyn.xml|
SAMPLE_HP_JOBS_XML|/Jobs/JobList|
SAMPLE_HP_LOGS_XML|/DevMgmt/ProductLogsDyn.xml|
"
}

save_monitor_sample() {
  local dir="$1"

  [ -n "$dir" ] || return 0
  printf '%s\n' "$SAMPLE_CUPS_STATUS" >"$dir/cups-status.txt"
  printf '%s\n' "$SAMPLE_ACTIVE_JOBS" >"$dir/active-jobs.txt"
  printf '%s\n' "$SAMPLE_IPP_ATTRS" >"$dir/ipp-printer-attributes.txt"
  printf '%s\n' "$SAMPLE_IPP_JOBS" >"$dir/ipp-jobs.txt"
  printf '%s\n' "$SAMPLE_HP_STATUS_XML" >"$dir/product-status.xml"
  printf '%s\n' "$SAMPLE_HP_JOBS_XML" >"$dir/jobs-joblist.xml"
  printf '%s\n' "$SAMPLE_HP_LOGS_XML" >"$dir/product-logs.xml"
}

parse_monitor_sample() {
  SAMPLE_CUPS_HEAD="$(queue_status_line "$SAMPLE_CUPS_STATUS")"
  SAMPLE_IPP_STATE="$(extract_ipptool_value "$SAMPLE_IPP_ATTRS" "printer-state")"
  SAMPLE_IPP_REASONS="$(extract_ipptool_value "$SAMPLE_IPP_ATTRS" "printer-state-reasons")"
  SAMPLE_IPP_QUEUED="$(extract_ipptool_value "$SAMPLE_IPP_ATTRS" "queued-job-count")"
  SAMPLE_IPP_JOB="$(first_line "$(extract_jobs_summary "$SAMPLE_IPP_JOBS")")"
  SAMPLE_HP_STATUS="$(extract_tag_value "$SAMPLE_HP_STATUS_XML" "pscat:StatusCategory")"
  SAMPLE_HP_JOBS_SUMMARY="$(extract_hp_job_list_summary "$SAMPLE_HP_JOBS_XML")"
  SAMPLE_HP_JOB="$(first_line "$SAMPLE_HP_JOBS_SUMMARY")"
  SAMPLE_HP_ERROR="$(first_line "$(extract_product_error_log "$SAMPLE_HP_LOGS_XML")")"
}

monitor_sample_is_active() {
  case "$SAMPLE_CUPS_HEAD" in
    *"now printing"*) return 0 ;;
  esac
  case "$SAMPLE_IPP_STATE:$SAMPLE_HP_STATUS" in
    processing:*|*:processing) return 0 ;;
  esac
  # The HP job list keeps completed jobs as history; only Processing ones are live.
  [ "$(count_matching_lines "$SAMPLE_HP_JOBS_SUMMARY" " state=Processing( |$)")" -gt 0 ] && return 0
  [ -n "$SAMPLE_ACTIVE_JOBS$SAMPLE_IPP_JOB" ] || [ "${SAMPLE_IPP_QUEUED:-0}" != "0" ]
}

print_monitor_sample() {
  local dir="$1"

  printf '[%s] cups="%s" ipp-state=%s ipp-reasons=%s queued=%s\n' \
    "$(date '+%Y-%m-%dT%H:%M:%S%z')" \
    "${SAMPLE_CUPS_HEAD:-unknown}" \
    "${SAMPLE_IPP_STATE:-unknown}" \
    "${SAMPLE_IPP_REASONS:-unknown}" \
    "${SAMPLE_IPP_QUEUED:-unknown}"

  [ -z "$SAMPLE_IPP_JOB" ] || printf '  ipp-job: %s\n' "$SAMPLE_IPP_JOB"

  if [ -n "$SAMPLE_HP_STATUS$SAMPLE_HP_JOB" ]; then
    printf '  hp-status: %s\n' "${SAMPLE_HP_STATUS:-unknown}"
    [ -z "$SAMPLE_HP_JOB" ] || printf '  hp-job: %s\n' "$SAMPLE_HP_JOB"
  fi

  [ -z "$SAMPLE_HP_ERROR" ] || printf '  hp-error-first-line: %s\n' "$SAMPLE_HP_ERROR"
  [ -z "$dir" ] || printf '  raw-sample-dir: %s\n' "$dir"
}

capture_monitor_sample() {
  local dir

  dir="$(monitor_sample_dir "$1")"
  collect_monitor_sample
  save_monitor_sample "$dir"
  parse_monitor_sample

  MONITOR_LAST_ACTIVE=0
  if monitor_sample_is_active; then
    MONITOR_LAST_ACTIVE=1
  fi

  print_monitor_sample "$dir" | strip_controls
}

run_monitor() {
  local seen_active=0
  local sample_index=1

  section "During Printing Monitor"
  note "Sampling every ${MONITOR_INTERVAL}s for up to ${MONITOR_SAMPLES} samples."

  while [ "$sample_index" -le "$MONITOR_SAMPLES" ]; do
    capture_monitor_sample "$sample_index"

    if [ "$MONITOR_LAST_ACTIVE" -eq 1 ]; then
      seen_active=1
    elif [ "$seen_active" -eq 0 ]; then
      note "Monitor stopping because no active print job was detected on the first sample."
      break
    else
      note "Monitor stopping early because the printer returned to idle after an active print state."
      break
    fi

    if [ "$sample_index" -lt "$MONITOR_SAMPLES" ]; then
      sleep "$MONITOR_INTERVAL"
    fi

    sample_index=$((sample_index + 1))
  done
}

# ---- entrypoint ----

run_prose_report() {
  report_quick_summary
  report_cups_jobs
  report_cups_errors

  collect_ipp_state
  report_ipp

  collect_hp_state "$HP_REPORT_ENDPOINTS"
  report_hp

  classify_health
  report_health_summary

  collect_snmp_state
  report_snmp

  report_interpretation
  report_repair_actions

  if [ "$MONITOR_PRINTING" -eq 1 ]; then
    run_monitor
  fi
}

# Runs before any repair, so that a run asked to keep evidence never goes without.
prepare_output_dir() {
  [ "$SAVE_RAW" -eq 1 ] || return 0
  OUTPUT_DIR="${OUTPUT_DIR:-./diagnostics-output/$(date +%Y%m%d-%H%M%S)}"
  mkdir -p "$OUTPUT_DIR" && [ -w "$OUTPUT_DIR" ] || die "Cannot write to $OUTPUT_DIR"
}

choose_queue() {
  if [ -z "$QUEUE" ] && [ -n "$HOST" ]; then
    # The printer is given, so the queue is only reported on.
    QUEUE="$(default_queue_candidates | head -n 1)"
  elif [ -z "$QUEUE" ]; then
    QUEUE="$(default_queue)" || exit $?
  fi
  [ -n "$QUEUE" ] || die "No CUPS printer queue found. Use --queue or --host."
}

main() {
  parse_args "$@"
  exit_early_for_help_or_errors

  have lpstat || die "lpstat is required"
  have curl || die "curl is required"

  prepare_output_dir
  choose_queue
  collect_cups_state
  resolve_printer_host
  run_repair_recipe

  if [ "$PLAIN_OUTPUT" -eq 1 ]; then
    run_plain_report
  else
    run_prose_report
  fi

  [ -z "$REPAIR_FAILURES" ] && [ "$STILL_WRONG" -eq 0 ] || exit 1
}

# Die of the signal itself so a calling script stops too.
stop_on_signal() {
  report_interrupted_repair >&2
  trap - "$1"
  kill -s "$1" "$$"
}

trap 'stop_on_signal INT' INT
trap 'stop_on_signal TERM' TERM
main "$@"
