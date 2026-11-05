# Opt-in iOS business-depth evidence

`fastbot.business-depth.example.json` is a **template with synthetic labels**, not a validated configuration for a real app. The retained local snapshot index has no usable reviewed business headings. This implementation has offline fixture and unsigned-build validation only; it makes no real-device business compatibility claim.

The source engine/model is unchanged. Default runs retain `accessibility_context_novelty`, `businessCoverageClaimed=false`, and business quality `status=not_configured`. To opt in, add `business_profile` to the normal host JSON configuration. Business mode requires source engine, read-only policy, and exactly `novelty_seconds: 180`; the native environment independently enforces these requirements. Existing `allowed_labels` is the sole reviewed click allowlist. A profile never authorizes actions, including record labels that match an observation prefix. Each intended record entry must already be individually allowed, and its fresh raw snapshot/native target must pass the existing policy before tapping.

## Literal, bounded profile schema

All shown keys are required except `entry_labels` on a business page and `record.identifier` on a detail page. Unknown keys are rejected at every level. No regular expressions or executable rules are accepted.

- `version`: integer `1`.
- `min_business_pages`: integer `1..16`, no greater than the number of pages whose `kind` is `business`.
- `min_distinct_details`: integer `1..100`.
- `require_catalogue`: boolean. If true, a catalogue page must be configured and its native entry must be verified.
- `pages`: `1..16` reviewed page definitions. At least one detail page is required. Each page has a unique literal `id`, a unique literal `header`, a `kind` of `business`, `catalogue`, or `detail`, a literal `scope_identifier`, and `1..8` unique `required_labels`.
- `entry_labels`: `1..8` unique literal click labels that may establish arrival at that page. Required for catalogue pages; business pages default to their literal header. These labels still need independent allowlist authorization.
- Detail `record`: literal `label_prefix` and optional exact accessibility `identifier`. Exactly one visible label in the reviewed scope must match both rules, with a nonempty suffix. The source click's complete label must equal `label_prefix + suffix` at arrival. The distinct identity includes detail page ID and record suffix.

Every string is nonempty, trimmed, at most 100 UTF-16 code units, and has no controls or invalid surrogates. Profile environment JSON is limited to 32,768 UTF-8 bytes. Native snapshots remain bounded by the existing traversal cap; observation resolution permits at most 128 reviewed selector nodes, at most 32 native matches per node, and a combined three-second lookup budget. There is only one pending click, up to 1,024 retained distinct details, and at most 4,096 retained transitions. Limits fail closed.

## What counts

A page needs exactly one visible reviewed scope, one globally unambiguous reviewed header inside that scope, and exactly one instance of every required label within it. Scope, header, required labels, and record labels require current native existence/hittability with exact identity and geometry. All must be fully within the viewport/scope and in the foreground app. This deliberately rejects ambiguous/background/hidden/offscreen observations; an app whose containers cannot supply this proof is unsupported until a reviewed compatible scope is supplied.

The first recognized non-detail context may establish initial context novelty. Subsequent new contexts require a successful native `CLICK` from a recognized source to the matching destination. Detail arrival additionally needs a matching current allowed record click no more than 60 seconds earlier (inclusive). Same-source settling observations retain the single pending click and keep the final outcome pending until resolved; another action, wrong/ambiguous page, backgrounding, or recovery invalidates it. A failed or disallowed click never pairs. Observed catalogue entry requires its actual successful native click and configured destination entry label.

`business_pages` counts only distinct verified `kind=business` page IDs. Catalogue and detail pages have their own evidence and do not satisfy that minimum. Repeated detail records can produce another verified arrival but cannot increase `distinct_detail_states` or novelty. `novelty_discoveries` includes verified page identities and distinct `(detail page, record)` identities. Raw title, unrelated text, scroll, traversal path, geometry, or viewport churn cannot create identities.

Separate business-transition and identity-novelty idle clocks start at native run entry. At either idle duration **>=180 seconds**, failure becomes permanent, before accepting a new observation. Recovery, passes, relaunches and context revisits cannot reset either clock. Successful business transitions refresh business activity; only new verified identities refresh novelty. The native runner rechecks the idle/deadline gate after costly observations, after fresh validation, and immediately before native dispatch, including activation/recovery/relaunch. Native calls already in flight cannot be preempted. Outcomes observed at/after the run deadline are not counted. A last executed action without a valid pre-deadline outcome snapshot leaves the final result pending and fails the depth gate.

## Evidence and host result

Native JSONL final summaries retain raw evidence and expose `exploration_quality`, `elapsedSeconds` from the native monotonic clock, `finalSnapshotAvailable`, `business_profile_configured`, `readOnly`, and actual runtime exclusion fields. Quality includes:

`business_pages`, `business_transitions`, `verified_detail_arrivals`, `distinct_detail_states`, `native_catalogue_reentries`, `novelty_discoveries`, `max_business_idle_seconds`, `max_novelty_idle_seconds`, `idle_limit_seconds`, `novelty_limit_seconds`, `passed`, `reasons`, `status`, `measurement`, `businessCoverageClaimed`, configured thresholds, and native transition/detail/catalogue evidence.

`excluded_modules`, `exclusion_runtime_verified`, and `executed_excluded_modules` retain actual policy configuration and executed-target audit information. Host `exploration/summary.json` retains the native summary and quality. `run-summary.json` mirrors quality and records `cleanup.scope=owned_host_processes`, `monitor_stopped`, and `performance_collector_stopped` after stopping the owned processes. A failed or missing requested native business gate, incomplete native run, or pending/missing final outcome changes an otherwise successful host exit to 7. Shared cross-platform acceptance is a separate adapter layer.

Offline checks: `bash tools/source-business-depth/run.sh`, `bash tools/source-readonly/run.sh`, `bash tools/source-engine/policy-test.sh`, and `PYTHONPATH=tools python3 -m unittest discover -s tools -p 'test_*.py'`.
