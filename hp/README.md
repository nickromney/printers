# HP Printer Diagnostics

This directory contains Bash-based diagnostic and repair tools for HP printers that expose a normal CUPS queue plus HP's embedded web server endpoints.

It is an unofficial compatibility tool for printers you own or administer. It is not affiliated with, endorsed by, or sponsored by HP. "HP" is used here only to identify the supported device family.

The main scripts are [`diagnostics.sh`](./diagnostics.sh), [`repair.sh`](./repair.sh), [`lucky.sh`](./lucky.sh), and [`prove-print.sh`](./prove-print.sh). The first two cover inspection and repair; the latter two cover one-command troubleshooting and ink proof-printing:

- **[`lucky.sh`](./lucky.sh)** — "I'm feeling lucky." Runs diagnostics, applies the repair recipe if the printer has a problem, then re-enables the Mac print queue if it is disabled, then sends a colour test page to prove the printer is working. The friendliest entry point for a non-technical user.
- **[`prove-print.sh`](./prove-print.sh)** — Sends a PostScript test page with one line in black ink and one line in colour (blue) ink. Use this to answer "has my colour cartridge run out?" with physical evidence on paper.

The diagnostic and repair scripts share the same layered checks but keep read-only inspection and repair actions separate:

- Local macOS and CUPS state
- IPP printer attributes
- HP LEDM XML endpoints under `/DevMgmt/...`
- HP service namespaces for firmware update, ePrint, and event history
- SNMP status and supply data

Both wrappers delegate to the shared implementation in [`lib/printer-common.sh`](./lib/printer-common.sh), which keeps the transport and parsing plumbing in one place. Queue and host discovery helpers shared with `prove-print.sh` live in [`lib/printer-discovery.sh`](./lib/printer-discovery.sh).

## Usage

### Not working? Just run this

```bash
chmod +x ./hp/lucky.sh
./hp/lucky.sh
```

`lucky.sh` auto-detects the printer, repairs it if needed, then prints a test page with black and colour ink. No other flags required.

If the Mac print queue is disabled, `lucky.sh` re-enables it, even if you paused it on purpose, and any jobs waiting in it will then print. With `--host` it leaves the queue alone, because the queue may belong to another printer, and prints the command to run instead.

Without `--queue` or `--host`, the scripts use the default print queue, or the only one. If there are several and no default, they stop and ask for `--queue NAME`.

Without `--host`, the printer's address comes from the queue: Bonjour, `ipp`, `ipps`, `http`, `https` or `socket`. Earlier versions found no printer behind the last three, and took the user name for the host in an address such as `ipp://user:password@host/`. An `lpd://` address is often a shared print server, so diagnostics and repairs use it only if you name it with `--host`. An `lpd` queue that macOS found through Bonjour names the device itself, so that one is used. An IPv6 address in brackets is not supported: no host is found, so name the printer with `--host`, and for `lucky.sh` and `prove-print.sh` the queue with `--queue` as well. Earlier versions took the part before its first colon for the host of an `ipp` or `ipps` queue. When matching a queue to `--host`, they also took the wrong host from a queue address with no path and an `@` after a `?`, such as `ipp://host?user=me@example`.

If the queue is holding new jobs (`cupsdisable --hold`), `lucky.sh` prints the `sudo cupsenable --release NAME` command and leaves it held.

`lucky.sh` repairs only a printer that is stuck or has logged an internal error. A printer that is busy is left alone, and so is one that waits for paper, a closed cover or similar: `lucky.sh` says what it needs. If a repair step failed, `lucky.sh` names it, still sends the test page, and exits 1.

A repair by `lucky.sh` also turns off HP web services, which remote printing and ink subscriptions use, if the printer reports them as not connected or shows a subscription warning. The script cannot turn them back on: you set them up again at the printer. `lucky.sh` now says so when it has done this. Earlier versions did not, and their comments called the step a reset of the cloud connection, which was wrong.

The repair command that `lucky.sh` and `prove-print.sh` suggest names the queue in use, and the host if you gave one or `lucky.sh` found its IPv4 address. Earlier versions named neither, so on a Mac with several printers the command could reset the default printer instead.

With `--host`, both `lucky.sh` and `prove-print.sh` use the one print queue on this Mac whose device is that host, so the test page comes out of the printer you named. If no queue or more than one matches, they stop and ask for `--queue NAME`. A `--queue` you give is used as it is.

### Prove the colour cartridge is working

```bash
chmod +x ./hp/prove-print.sh
./hp/prove-print.sh
```

Sends a PostScript page with one black line and one blue line. If the blue line doesn't print, the colour cartridge needs replacing.

### Advanced usage

Run these from the repository root:

```bash
chmod +x ./hp/diagnostics.sh
chmod +x ./hp/repair.sh
./hp/diagnostics.sh
./hp/diagnostics.sh --save-raw
./hp/diagnostics.sh --monitor-printing --interval 3 --samples 20 --save-raw
./hp/diagnostics.sh --queue HP_Test_Series__ABC123_
./hp/diagnostics.sh --host 192.0.2.25 --output-dir ./hp/diagnostics-output
./hp/diagnostics.sh --host 192.0.2.25 --plain
./hp/repair.sh --execute --host 192.0.2.25 --save-raw
./hp/repair.sh --fix --host 192.0.2.25 --plain
```

`diagnostics.sh` is read-only. `repair.sh` prints help by default and only performs mutation when you opt into `--execute` or `--fix`.

An idle local queue does not establish printer readiness. If neither HP nor IPP
status can be observed, the plain summary reports `print_engine_health=unknown`;
queue and cloud health retain their separate evidence.

`print_engine_health` is one of:

| Value | Meaning |
| --- | --- |
| `healthy` | Ready, with nothing in progress. |
| `active` | Busy. This includes a full spool while IPP shows a job printing, and copies, scans and faxes, which are named. |
| `needs-attention` | Waiting for a person; `print_engine_detail` says for what. |
| `stuck` | IPP says the printer is idle, but its spool is full or HP still lists the same print job as processing after a second look, 5 seconds later (`HP_STUCK_RECHECK_SECONDS`). |
| `degraded` | Known to be free, but its internal error log is not empty. |
| `unknown` | Its state could not be read, or not well enough to tell whether a job is printing, for example because IPP did not list its jobs, or HP's job list gave no answer. |

`mac_queue_health` is `healthy`, `active`, `degraded` (disabled), `held` (holding new jobs) or `unknown`.

Use `--plain` on either wrapper when you need a stable `key=value` summary for scripts or fixtures instead of the full prose report. The repair script keeps the full repair steps behind the recipe so the public surface stays simple.

When `--save-raw` is enabled, the script writes the unmodified responses to a timestamped directory so you can inspect the raw IPP, XML, and SNMP output later. What it shows in the terminal has control characters removed, because a printer could use them to hide or fake lines; earlier versions showed them as they came. Open a raw file in an editor rather than with `cat`.

When `--monitor-printing` is enabled on `diagnostics.sh`, the script keeps sampling the live queue and printer state while a job is in flight. It captures:

- CUPS queue state and active jobs
- IPP printer state and `printer-state-reasons`
- IPP job state and progress counters
- HP `ProductStatusDyn.xml`
- HP `/Jobs/JobList`
- HP `ProductLogsDyn.xml`
- HP firmware-update, ePrint, and event-table endpoints

### What `repair.sh --execute` does

It is for a printer you know is stuck: it does not check first, and it also ends a job that is printing normally. If the host name has no address, it stops before changing anything. Otherwise it reads the state of the printer's jobs and web services, then runs these steps:

1. `soft-reset-pjl`: sends a soft HP PJL reset over TCP port `9100`. This is a network soft reset, not a factory reset. Left out while the printer copies, scans, faxes or runs any other job that is not a print job. If the job list cannot be read, a note is printed and the reset is still sent; it may then end any job, copies, scans and faxes included.
2. `cancel-connecting`: disables HP web services with a `PUT` of the writable fields to `/ePrint/ePrintConfigDyn.xml`, then checks that they are off. On tested printers this sets `RegistrationState=unregistered` and clears the HP Connected / Instant Ink panel warning without touching the local print queue. The script cannot register the printer again, so it acts only if the state read before the reset clearly says not connected, or the subscription shows a warning. It leaves them alone if any part of the state is not reported.
3. `experimental-clear-jobs`: cancels print jobs that were `Processing` before the reset and still are, through HP's `/Jobs/JobList/{id}` API. If one remains and no other job is running, it sends a second reset. Jobs of any other category, or with none, are named and left alone. A job whose address is not a plain path on the printer is named and not cancelled.

It exits 1 if a step failed, which includes state that could not be read. `--plain` names each failed step as `repair_failed=STEP`, and each step left out as `repair_skipped=STEP` with a `repair_skipped_reason`. `lucky.sh` runs it with `--only-if-stuck JOBS`: it then looks again right before it resets the printer, turns off web services or cancels each job, and leaves that step, or the rest of it, out unless the printer is still stuck or degraded, both job lists can be read, and the print jobs are the ones `lucky.sh` saw. If it holds back it says why, and exits 1 only if a fault remains. A job that starts between that last look and the change can still be lost.

If you interrupt it, it says which steps were done and which were not.

## What It Surfaces

- Current queue state and recent jobs
- Recent CUPS errors
- `printer-state`, `printer-state-reasons`, queue depth, uptime, alerts, and marker levels from IPP
- Repeated during-printing samples so transient states are not missed
- HP status, event codes, hidden error log entries, usage counters, jam and mispick history, and consumable details from the embedded web server
- Firmware revision, service ID, firmware-update state, ePrint connection state, consumable-subscription state, and device event history
- SNMP printer status and supply levels

## Docs

- [`docs/diagnostic-approach.md`](./docs/diagnostic-approach.md)
- [`docs/hp-ledm-endpoints.md`](./docs/hp-ledm-endpoints.md)

## Verification

Run these from the repository root:

```bash
make lint        # shellcheck
make test        # bats suites
make complexity  # fail if any bash function exceeds cyclomatic complexity 10
make mutation-execute SCRIPT=hp/lib/printer-common.sh  # mutation testing against the bats suites
```

The mutation runner deletes its report directory and makes it again on every run, `--dry-run` included. It refuses a `--report-dir` that is not an earlier run, or that holds a file the runner does not write itself, such as your own notes; earlier versions deleted whatever was there.

The mutation and complexity runners under `scripts/` are vendored from the `platform` repository.
