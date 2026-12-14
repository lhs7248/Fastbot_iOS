# Fastbot iOS Discovery Implementation Plan

> **For agentic workers:** Execute inline using executing-plans, with test-driven-development and verification-before-completion. No agent delegation requested.

**Goal:** Restore broad, auditable safe exploration under native Reuse and prevent narrow looping runs from passing broad-coverage acceptance.

**Architecture:** Separate the approved catalogue inventory and candidate scheduling from workload result verification. A planner only selects among policy-admitted candidates; it cannot authorize actions or refresh the 180-second clock. Host coverage validation consumes paired runtime evidence and retains a separate decision from tool health.

**Tech Stack:** Objective-C/Foundation/XCTest, existing native C++ Reuse, Python unittest and JSONL.

## Global Constraints

Native Reuse; read-only; 180-second actual-work idle; no target app restart; iPhone 13 Pro only; CPU/memory until workload end; bounded artifacts; Android read-only reference only.

## Task 1 — Regression evidence and contract
- [x] Trace native policy, candidate filtering, Reuse boundary and host acceptance.
- [x] Read Android declarative schema and existing iOS trace without operating devices.
- [x] Add `tools/discovery_audit.py` and `tools/test_discovery_audit.py`. Replay latest trace; distinguish 165 structural entries from executed modules, repeated records from interaction types. Missing complete runtime evidence fails the new gate.
- [x] Persist old-run audit separately; never edit original evidence.

## Task 2 — Remove fixed-route discovery restriction
Files: `Fastbot-iOS/SourceEngine/FBDiscoveryPlanner.h`, `.m`; `FBReadOnlyPolicy.h`, `.m`; `FBSourceExplorer.m`; `tools/source-discovery/test.m`, `run.sh`.
- [x] Tests: a fourth reviewed catalogue module is eligible; untried safe detail controls precede back; unsafe/disabled candidates never become eligible; reused actions remain possible; repeated no-effect paths have bounded cooldown; new record IDs cannot grow the semantic action table without bounds.
- [x] Implement planner with `initWithProfile:allowedLabels:`, `observePage:atTime:`, `preferenceForPage:`, `recordExecutedAction:target:page:`, `evidence`. Candidate decisions use only admitted projected nodes. Module arrival requires executed entry and matching header.
- [x] Wire opt-in `discovery_profile` from validated host config to native environment, preserving default legacy fixtures. New long-run config requires discovery coverage contract.
- [x] Add audit fields identifying discovery scope, selected semantic key, candidate counts and planner evidence. Keep raw native execution lookup and 180-second workload verification unchanged.

## Task 3 — Coverage gate and offline checks
Files: `tools/discovery_audit.py`, `tools/run_fastbot.py`, `tools/acceptance.py`, `tools/test_discovery_audit.py`.
- [x] Count verified modules from paired workload observations; distinct logical interaction kinds independent of records; repeated paired observations are genuine repeat load, not new coverage.
- [x] Missing discovery telemetry, insufficient module breadth, insufficient logic diversity and narrow windows must fail independently of old gates. Integrate new gate before host final exit code.
- [x] Run Foundation native planner/read-only/guard and native Reuse integration; Python config/acceptance/report/collection suites. Save command results.

## Task 4 — Calibrate then promote
- [ ] Audit candidate modules and detail action semantics against available source and real snapshots; scope configuration to reviewed entry pages only.
- [x] Real iPhone short run with preserved target PID and all collectors. No manual in-run navigation. Inspect rejected candidates and results per module.
- [ ] Extend adapters for actual blockers using regression fixtures. Empty/permission-limited pages remain explicit gaps.
- [ ] Only after 10-minute breadth and 30-minute rolling checks pass, repair detached service wrapper preflight, pin source/config digest, start 610-minute job and verify independent parent/process collection.
- [ ] Final acceptance after continuous workload end. Do not claim broad exploration or 10 hours until evidence exists.

Validation examples: `bash tools/source-discovery/run.sh`; `bash tools/source-readonly/run.sh`; `bash tools/source-guard/run.sh`; `bash tools/source-engine/policy-test.sh`; `PYTHONPATH=tools python3 -m unittest discover -s tools -p 'test_*.py'`. Each implementation step starts with an observed failing behavior test. Original dirty files are preserved; work is isolated until targeted patches pass review.

## Promotion status (2026-11-10)

Implementation and offline regression are complete for the first discovery tranche; device breadth acceptance is **not passed**. Five reviewed destinations were reached in calibration 3, but only two produced validated work. Calibration 4 proved the H5 back control was selected and resolved uniquely, yet center taps had no effect; the 180-second guard stopped it. This is execution failure, not successful navigation. Calibration 5 tests the captured leading-icon hit area inside the revalidated native element. No 30-minute or 610-minute run is authorized by the promotion gates yet.

The remaining delivery is measurable: obtain at least three effective modules and two reentries with work, adapt remaining Android-declared entries using iOS evidence, then pass 10-minute and 30-minute contracts. Empty datasets and unavailable exits are explicit gaps; do not rerun unchanged configurations or reduce the contract to manufacture a pass.
