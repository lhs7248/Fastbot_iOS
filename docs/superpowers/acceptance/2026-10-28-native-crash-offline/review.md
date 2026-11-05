# Offline iOS native crash collection review

Scope: brief, implementation report/diff, current native collector/host/acceptance/report/tests, and installed pymobiledevice3 11.40.2 source. Read-only local review only: no imports that contact devices, device commands, tests, builds, or repository edits. Only this requested report was written.

## Assessment

**Final assessment: clear for the requested offline implementation scope; the single P2 finding below is now resolved.** No remaining concrete blocker or false clean-acceptance path was established in the follow-up. API usage matches the installed local SDK, and the inspected collection operations are read-only. Real-device behavior remains unverified. The original finding is retained below as review history, followed by the resolution evidence.

## [P2, resolved] Retain complete crash files acquired before the same snapshot fails

**Locations:** `/Users/lhs/Desktop/workspace/APM/logan-env/Fastbot_iOS/tools/native_crash.py:173-186`, with discard at100-102 and120-136.

The worker writes each successfully checked raw file at182 and accumulates its hash/path in memory, but writes the manifest only after *every* file, repeat inventory and final clock check succeeds (186). A later error exits the worker with no usable manifest. `snapshot` immediately raises on nonzero exit and requires `complete=True`; `finish` only appends snapshots that returned successfully. If the first post export fails after reading a valid target crash, `snapshots` remains empty and the second snapshot is not attempted. The already acquired positive file is never assessed.

Concrete code path (static reproduction, not executed by reviewer): baseline exports successfully; post inventory has `/App.ips` followed by `/other.ips`; the first file is a valid target bug309 with unambiguous identity and a timestamp well inside the workload interval. Its read and before/after metadata checks succeed and `0000.raw` is written. Reading/stat-ing the second file then raises an AFC error, or it exceeds the size bound. The worker exits nonzero before manifest creation. `finish` records incomplete collection with no findings and `status=not_evaluated`; HTML lacks the target crash, although its full raw report was already obtained. A repeat-inventory failure after every file was copied has the same loss.

This violates the required failure precedence and the report's claim that confirmed crashes survive export failure. The existing regression covers a fully successful first snapshot followed by a failing second snapshot, not partial success *inside* the first snapshot.

Persist per-file provenance incrementally or emit an explicit incomplete manifest on exceptions, and allow the parent to recover only hash-verified, fully read entries for positive classification. Incomplete/failed export must never supply clean acceptance. Preserve enough clock/identity evidence to determine which findings remain attributable; clock-invalid data must remain unknown. Add an offline fake-AFC regression that returns one valid target crash then fails on another file, and assert failed native status plus incomplete collection. Also cover a first post export timing out after a completed entry if recovery is supported on abrupt worker termination.

## Missing baseline concern: resolved in current host path

`assess` itself still rejects a missing baseline before walking reports, which is appropriate for clean coverage. Current `finish:135` separately assesses each acquired post snapshot using an empty baseline *only for finding extraction* when the real baseline is missing. The main result remains incomplete because its baseline count/coverage is unavailable. Positive findings overwrite only the failure status; they cannot establish clean collection. `test_native_failure_survives_missing_baseline` covers this path. This fixes the initial concern raised during review; it is not an additional open finding.

## Actual installed API/read-only compatibility

Inspected `/Users/lhs/Desktop/workspace/APM/logan-env/Fastbot_iOS/.fastbot/venv/lib/python3.9/site-packages/` directly:

- `pymobiledevice3/services/crash_reports.py`: `CrashReportsManager.__init__` creates the copy-mobile AFC service; async context entry does not flush/move. `ls('/', depth=-1)` is async and returns path strings. `clear`, deletion-capable `pull`, and `flush` are separate methods not invoked here.
- `services/afc.py:750` returns `st_ifmt`, integer `st_size`, and converted metadata. `get_file_contents:975` reads bytes; `fopen:835` defaults to `mode='r'`. Worker field/method use matches these definitions.
- `lockdown.py:1370` defines async `create_using_usbmux(serial=..., autopair=False)`. `_handle_autopair:931` first validates existing pairing and returns without new pairing when disabled. Lockdown supports async context cleanup. Explicit paired-state rejection is consistent.
- The installed executable has an explicit absolute interpreter shebang matching `worker_python`'s accepted form. An unsupported launcher form fails closed instead of using the wrong interpreter.
- Local `pycrashreport/crash_report.py:239-242` corroborates Apple's header timestamp shape with fractional seconds and a separated numeric timezone. The parser's explicit `%Y-%m-%d %H:%M:%S.%f %z` fallback handles that shape, including Python3.9 where `fromisoformat` is narrower. Body/header timezone qualification and agreement are required. No real device report compatibility is claimed from this static inspection.

## Evidence classification and lifecycle

- Supported modern two-object309 reports require matching bundle plus resolved executable; conflicting header/body identity is incomplete. Restarted PID does not suppress a valid finding. Unclassified, malformed, unsupported Jetsam298/legacy text, boundary-ambiguous or future target reports do not pass. Confirmed old/unrelated reports and unchanged baseline bytes are excluded. Unsupported *new* records conservatively block clean coverage.
- Two stable post snapshots plus a minimum10-second settling interval are required for a clean bound result. Baseline disappearance and post changes block clean coverage; fully acquired first-post positive findings survive later replacement, deletion or second-export failure. Delayed/unreported terminations and Jetsam remain explicitly outside the clean observation claim.
- Baseline precedes prelaunch. Actual executable resolution updates settings/report; the observation window covers prelaunch/restarts and ends after owned workload collectors stop. Exact run/target/window/provenance/count binding is enforced by the shared acceptance adapter. Wrong-run/target/unbound clean objects cannot pass. JS/XCTest failure or attributable native failure wins over the other channel's unknown state.
- Snapshot workers inherit the held device-lock descriptor, check platform/device identity, launch in their own process group, and have30-second work plus bounded TERM/KILL/reap cleanup. The parent keeps the lock through collection/finalization. Interruptions mark incomplete/interrupted evidence and nonzero exit. Worker connections are scoped async contexts.
- Native non-pass changes nominal host success to nonzero. Raw files remain local. JSON/HTML include findings/categories, summary/manifest links and scope limitations; native failures override the completed banner. No native engine, readonly action policy, or permanent180-second business gate changes were introduced in the reviewed increment.

## Validation inspected, not rerun

The final log inspected during review reports **94 tools tests passed** (`ios-tools.log`); the implementation report initially named92 and should be refreshed to the final count. Shared Android acceptance log records14 passed. Parent/implementation report also records performance40 and JS-monitor15. Tests use mocked SDK modules/subprocesses and local fixtures. The actual worker API-shape fixture is useful but does not validate real-device permissions, report visibility/delay or service behavior.

The collector and clean acceptance remain **offline implemented, not device verified**. This review does not authorize or perform device access. The partial-export failure-precedence issue is closed by the follow-up below.


## Follow-up: partial export retention — resolved

Reviewed current `tools/native_crash.py` and `tools/test_native_crash.py`, refreshed implementation report, and supplied final logs without executing tests or touching devices/repository source.

- `native_crash.py:189–225` now publishes an atomic `complete=false` manifest after the initial aligned device-clock sample and after each successfully metadata/size-checked raw file. The complete flag is set only after inventory recheck, final clock validation and async connection cleanup. A later AFC error or timeout leaves a verified prefix rather than unreferenced raw bytes.
- `native_crash.py:128–149` performs bounded process-group termination and wait/reap before partial recovery on the normal timeout/interruption path. Failed export remains an exception; attached `native_files` is supplemental failure evidence, never a successful return.
- `native_crash.py:89–119` checks exact device identity, required initial aligned clock evidence, plain four-digit local filenames, unique local/remote entries, bounded count/size, no symlink/path escape, matching byte count and SHA-256, and UTF-8 decoding. Invalid evidence cannot contribute a finding. Fresh unique results directories are created without `exist_ok` by `run_fastbot.py:327–333`; normal lifecycle does not reuse another run's snapshots. Clock and workload-boundary ambiguity remain fail-closed for classification.
- `native_crash.py:153–176` keeps partial exports separate from completed snapshots, passes no complete post inventory to the primary assessment unless two full snapshots succeeded, and only merges positive findings from partial exports. Failure still records its error and incomplete collection. Thus a valid partial crash yields `failed` plus `incomplete`, while an empty/unsupported/invalid partial cannot establish clean acceptance. A missing baseline still blocks clean acceptance while retaining attributable positive reports.
- `test_native_crash.py:196–247` exercises the actual worker with fake AFC: first valid crash, then stat failure; manifest recovery after worker error and simulated timeout; corrupted hash/path/missing-clock rejection. The earlier timeout regression at164–172 separately checks lock forwarding and group cleanup. The mocked timeout case does not independently establish real process or real-device service behavior, which remains outside this offline review.

Inspected final logs: **97 tools tests passed** (`ios-tools.log`, 0.188s), **28 native tests passed** (`green-partial-worker.log`, 0.054s). Parent reports unchanged performance40/JS15/shared14 passing. No tests were rerun by this reviewer. No additional concrete issue was found in the fix. The original P2 is closed; readiness is limited to the offline implementation and recorded mocked validation, with real-device collection explicitly pending.
