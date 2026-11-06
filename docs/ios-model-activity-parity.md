# iOS model Activity alignment

Android passes the native Activity name into Reuse. iOS now passes activityKey, derived from one unambiguous visible centered header and bundle ID. Duplicate header labels are deduplicated. Missing or conflicting headers fall back to the structural pageKey. Layout pageKey remains available for evidence and state granularity; the native Reuse action selection algorithm and read-only exclusions remain unchanged.

Offline tests verify identical titles with different layouts share activity identity, while distinct titles and layouts remain distinguishable. This change has not yet passed device exploration or ten-minute acceptance. Header identity is a heuristic and can merge pages sharing a title; it does not establish business correctness or coverage.
