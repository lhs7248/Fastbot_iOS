# Offline iOS native crash collection implementation

Status: implemented and locally tested; **no device discovery, connection, command, collector, or device probe was executed**. No native builds, commits, or pushes. Existing dirty work preserved. Capability documentation is left to the parent reviewer.

## Behavior and scope

`tools/native_crash.py` adds independent acquisition of OS crash-report files through `CrashReportsManager` / `com.apple.crashreportcopymobile`. The real-run lifecycle takes an exported baseline before target prelaunch, resolves the actual executable as before, runs the existing workload, stops the owned monitor/performance processes, records the workload end boundary, and takes two exported post snapshots separated by 10 seconds. The native snapshot subprocess receives the existing device lock descriptor; the worker checks the descriptor's device/platform ownership record, explicitly selects that UDID, and disallows new pairing. Its interpreter comes from the configured pymobiledevice3 executable's absolute shebang. Each export is bounded to 30 seconds, starts an owned process group, and is terminated/killed and reaped on timeout/interruption.

The worker enumerates recursively, checks regular-file metadata before/after reads, copies bytes without deletion, checks enumeration stability, writes SHA-256 manifests and raw local files, and reads `TimeIntervalSince1970` at both ends to reject uncertain device/host clock alignment (>1 second skew or request latency). The evaluator treats reports within 2 seconds of workload boundaries as time-ambiguous. Export errors, changed/vanished inventories, unsupported formats, unknown classifications, identity conflicts, ambiguous/naive dates, future reports, missing baselines, and partial files prevent clean acceptance. Stale timestamps and unchanged baseline reports are excluded. Matching uses bundle identifier AND resolved executable, with header/body consistency; PID is retained only as evidence and does not gate identity. PID restarts are not classified as crashes.

Supported classification: modern Apple two-object JSON `.ips` reports with `bug_type=309`, matching target identity, timezone-qualified dates, and an explicit exception or termination block. Categories are `native_crash` and `os_termination`; explicit watchdog/FrontBoard and EXC_RESOURCE reports are system terminations even when an EXC_CRASH block is present. Unknown exception/termination types remain incomplete. **Jetsam (`298`), legacy textual `.crash`, and other report types are explicitly unsupported and make collection incomplete when newly observed.** This is not comprehensive OS fault/OOM coverage.

A clean native observation means only: the bounded baseline/post export completed and no matching supported report was observed in that window. Reports may appear after the 10-second settling interval, may never become visible in this read-only service, or may never be generated. No mover/flush is invoked. No claim is made that every termination was excluded or that a device was verified. Even a report-free complete observation retains this limitation in JSON and HTML.

Independent JS/XCTest and native verdicts combine with failure precedence. Clean stability requires complete native evidence bound to the exact run id, bundle, resolved process, workload window, counts, provenance, raw directory, two post snapshots, and settling interval. Wrong-run/wrong-target claims cannot pass. A confirmed crash survives later malformed/replaced post files, failed exports, or a missing baseline. Final host exit reflects the native gate even outside read-only mode. Report-writing exceptions during native finalization become incomplete native evidence while normal run-summary/acceptance finalization continues.

HTML/`issues.json` show native status, native findings/categories, manifest/summary links, scope and Jetsam limitations. Native failures cannot show the completed banner. Raw reports remain local, including unrelated reports, and should be handled as private run evidence.

## Local source evidence (read only)

Installed package: `.fastbot/venv/lib/python3.9/site-packages/pymobiledevice3-11.40.2.dist-info/METADATA`.

- `pymobiledevice3/services/crash_reports.py`: manager constructor selects copy-mobile AFC; `__aenter__` returns manager without flushing; `ls(path, depth)` enumerates via AFC. `parse` itself uses `afc.get_file_contents`. `flush`, `clear`, and deletion-capable `pull` are separate methods and are not used by this collector. `pull` uses `ignore_errors=True`, so it was deliberately avoided for complete evidence acquisition.
- `pymobiledevice3/services/afc.py`: `stat` returns integer `st_size` and file types; `get_file_contents` reads the named file.
- `pymobiledevice3/lockdown.py`: `create_using_usbmux(serial=..., autopair=False)` has an async signature and explicit serial selection. `_handle_autopair` validates existing pairing, then returns without `pair()` when autopair is false. `paired` identifies an established session. `get_date` reads `TimeIntervalSince1970`; collector uses that value directly to avoid the helper's naive local datetime conversion.
- No installed SDK entrypoint or device API was executed during inspection/tests. Worker API tests replace all SDK modules with local fake async classes and use a temporary local lock file.

## Validation

All test entrypoints were inspected before execution; subprocess tests use local temporary fake executables, mocks, or temporary lock files. No tests invoke real device services.

Final commands and results:

- `python3 -m unittest discover -s tools -p 'test_*.py'`: **97 passed** (`ios-tools.log`). Includes parser, worker API-shape, timeout/lock, host lifecycle, HTML and shared acceptance regressions.
- `python3 -m unittest discover -s tools/performance -p 'test_*.py'`: **40 passed** (`ios-performance.log`).
- `python3 -m unittest discover -s tools/js-monitor -p 'test_*.py'`: **15 passed** (`ios-js-monitor.log`).
- `python3 -m unittest discover -s ../Fastbot_Android/tools/stability/tests -p test_acceptance.py`: **14 passed** (`android-acceptance.log`).
- `cmp` verifies iOS/Android acceptance evaluators and shared acceptance tests are byte-identical.

RED evidence: `red.log` (feature initially absent), `red-html.log`, `red-retention.log`, `red-clock.log`, `red-binding.log`, `red-missing-baseline.log`, `red-classification.log`. GREEN evidence: `green-initial.log`, `green-native.log`, `green-host.log`, and the four final suite logs. Relevant regressions include multiline JSON, timezone offsets, old/future dates, missing/conflicting identity, unsupported Jetsam/text, malformed/partial export, baseline exclusion/disappearance, CRLF byte preservation, overwritten first failures, timeout cleanup, no-report snapshots, partial settling snapshots, missing baseline, exact run provenance, and full host acceptance.

## Review contents and preserved dirty work

Task files: `tools/native_crash.py`, `tools/test_native_crash.py`; changes to `tools/run_fastbot.py`, `tools/acceptance.py`, `tools/performance/report.py`, `tools/performance/view.py`, and related Python tests. Android shared evaluator/test copies updated identically. No business/native engine or permanent watchdog behavior was changed.

`review.diff` includes all task files including untracked files. The repository already had extensive dirty changes and several acceptance files were untracked before this task; for those files the diff necessarily contains their pre-existing content too. Existing edits to run_fastbot/view remain present. Nothing was reset/stashed/committed. The diff is a review artifact, not an isolated commit patch against a clean original tree.


## Independent review follow-up: partial worker export failures

Fixed a failure-precedence hole found by independent review: a worker could fully validate and save a target crash, then encounter an AFC error on a later file before publishing its final manifest. The parent previously discarded that already verified positive report. The worker now atomically publishes an incomplete manifest after the initial clock check and after each complete metadata/size/hash-verified file. The complete manifest is published only after the whole export, inventory recheck, final clock check, and connection cleanup succeed.

After a nonzero worker exit, timeout, interruption or incomplete manifest, the parent first terminates/reaps its child, then reads only a validated partial manifest. Device identity, initial aligned clock evidence, bounded plain local filenames (no traversal or symlinks), byte lengths, SHA-256 values and unique remote/local names remain mandatory. Partial snapshots can contribute confirmed findings only; they never count as a completed post snapshot or clean collection. Subsequent errors remain in the summary, `collection` stays `incomplete`, and confirmed native findings retain `status=failed`.

Added actual fake-AFC regressions that successfully export the first target crash and then fail on the next file; both a simulated worker export failure and a parent timeout preserve the crash. Tampered partial path/hash/clock evidence produces no finding and cannot pass. `red-partial-worker.log` records the regression before the fix; `green-partial-worker.log` records 28 native tests passing after the fix. The complete tools suite now passes 97 tests; unchanged performance/JS suites remain at 40/15 passed and shared Android acceptance at 14 passed. All tests are offline local mocks, including the fake SDK modules. No device access was used.
