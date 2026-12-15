# hotpath.mbt

MoonBit-first application profiling toolkit inspired by [pawurb/hotpath-rs](https://github.com/pawurb/hotpath-rs).

The runtime provides portable explicit scoped timing (including error-safe `raise` measurement and zero-overhead enable/disable toggles), deterministic O(1)-indexed aggregation, bounded distribution statistics, snapshots, merge/reset hooks, aligned terminal tables, versioned JSON import/export, Prometheus exposition, and offline CI regression comparison. CPU/allocation sampling is intentionally left to profilers such as `moon-pprof`; future hotpath.mbt tooling will correlate those samples with application-level instrumentation.

## Installation

Add version 0.2.1 of the module:

```sh
moon add f4ah6o/hotpath@0.2.1
```

Import the `src` package in the consuming package's `moon.pkg`:

```moonbit
import {
  "f4ah6o/hotpath/src" @hotpath,
}
```

## Quick start

```moonbit
let profiler = @hotpath.Profiler::new()

let value = profiler.measure("parse", fn() {
  // work
  42
})

profiler.measure("render", fn() {
  // more work
  ()
}) |> ignore

// Aligned, human-readable terminal table (sorted by total time descending)
println(profiler.render_table())

// Machine-readable TSV, versioned JSON (`hotpath.report.v1`), or Prometheus
println(profiler.render_text())
println(profiler.render_json(metadata=[("workload", "demo")]))
println(profiler.render_prometheus(prefix="myapp"))
```

For fallible functions that `raise` errors, use `measure_raise`, `measure_with_raise`, `measure_ns_with_raise`, or `measure_native_ns_raise` — elapsed time is recorded even when the closure raises, and the original error is re-raised unchanged.

To turn profiling off without changing call sites, call `profiler.set_enabled(false)`. When disabled, `measure*` executes the closure directly without reading the clock or updating aggregates.

For deterministic tests or a target-specific high-resolution clock, inject a clock:

```moonbit
let tick = Ref::new(0L)
let now = fn() {
  let current = tick.val
  tick.val = current + 10L
  current
}

profiler.measure_with("fake", now, fn() { () }) |> ignore
```

Durations are stored in milliseconds on `Profiler`. The default clock uses `moonbitlang/core/env`. The aggregation core is clock-independent, so platform-specific monotonic adapters do not change the aggregate model.

### Opt-in nanosecond measurements

For sub-millisecond application spans, use the separate `ProfilerNs` facade.
The original `Profiler`, millisecond fields and TSV report format are unchanged.

```moonbit nocheck
let profiler = @hotpath.ProfilerNs::new()
let value = profiler.measure_ns_with("input.handle", monotonic_now_ns, () => work())
println(profiler.render_table())
```

`measure_ns_with` accepts caller-supplied nonnegative monotonic nanosecond
timestamps; check the source clock's actual resolution and bound the label
vocabulary. Native builds also provide `measure_native_ns`,
`measure_native_ns_raise`, and `native_clock_resolution_ns()`. POSIX targets
use `clock_gettime(CLOCK_MONOTONIC)` and `clock_getres(CLOCK_MONOTONIC)`;
Windows uses `QueryPerformanceCounter` and `QueryPerformanceFrequency`. The
clock has an arbitrary origin and is independent of wall-clock adjustments;
suspend behavior is defined by the operating system. Nanoseconds are the
storage unit; neither API promises nanosecond accuracy or resolution. The
native adapter is available on Linux, macOS, and Windows, and is omitted on
JavaScript targets. Backward/invalid clocks omit samples and increment
`invalid_clock_samples`. `record_ns` rejects negative values. Totals saturate
at Int64 maximum with an explicit `total_saturated` flag; excess calls at Int
maximum are dropped and reported by `dropped_samples`. `ProfilerNs::merge`
combines aggregates, histograms, saturation flags, and diagnostics across
profilers. Reset clears data and diagnostics. Histogram percentiles remain
bounded estimates. `ProfilerNs` is synchronous, not thread-safe, and does not
retain raw samples, install a clock or subtract its instrumentation overhead.
Capture bounded raw samples in the calling harness and measure that overhead
separately when evaluating a regression.

Each label also owns a fixed 64-counter logarithmic histogram. Distribution memory is therefore bounded independently of observation count. `p50_ms`, `p95_ms`, and `p99_ms` are deterministic bucket estimates capped by the observed maximum; raw samples are never retained. `Profiler::merge` combines both aggregate counters and histogram buckets while preserving deterministic label order.

### Versioned JSON reports and offline regression checks

Export a deterministic, schema-versioned report (`hotpath.report.v1`) with lossless 64-bit integers and parse it back offline in CI:

```moonbit nocheck
let baseline_json = baseline.render_json(metadata=[("sha", "abc1234")])
let baseline_report = @hotpath.parse_report_json(baseline_json).unwrap()
let candidate_report = candidate.to_report(metadata=[("sha", "def5678")])

let policy : @hotpath.RegressionPolicy = {
  ..@hotpath.RegressionPolicy::default(),
  metric: P95,
  max_relative_regression_pct: 10,
  min_absolute_regression: 500L,
  min_calls: 10,
}

let diff = @hotpath.compare_reports(baseline_report, candidate_report, policy~)
println(diff.render_text())
println(diff.render_json())
```

`compare_reports` returns `Pass`, `Fail`, or `Incomparable`. Schema mismatches, unit mismatches, empty baselines, insufficient calls (`min_calls`), invalid/backward clock samples, dropped samples, and saturated totals are reported as `Incomparable` rather than silently passing.

## Current scope

- explicit scoped timing via `Profiler::measure`, `measure_with`, `measure_raise`, and `measure_with_raise`
- zero-overhead enable/disable toggles (`set_enabled` / `is_enabled`) and single-label lookup (`get`)
- repeated-label O(1)-indexed aggregation with deterministic insertion order
- nested measurements
- calls / total / min / max / integer average
- bounded p50 / p95 / p99 estimates
- deterministic `Profiler::merge` and `ProfilerNs::merge`
- aligned terminal tables (`render_table` with `% total`, human-readable duration units, and sorting)
- machine-readable TSV (`render_text`), versioned JSON (`hotpath.report.v1` export & lossless `Int64` parser), and Prometheus text exposition (`render_prometheus`)
- deterministic offline regression comparison (`compare_reports`, `RegressionPolicy`, `ComparisonReport`)
- deterministic reset/test hooks
- M0-vs-M1 native micro-benchmark in CI
- native monotonic nanosecond adapter and clock/measurement overhead benchmarks

Not yet implemented: source rewriting for `#hotpath.measure`, CPU/allocation correlation, MCP server, and HTTP/I/O/channel/lock adapters. These are tracked as repository-local design packets under `issues/`; GitHub Issues are intentionally not used.

## Terminal report example

Run a small example that prints an aligned terminal table and an offline baseline-vs-candidate regression check:

```sh
moon run --target native examples/terminal_report -q
```

The example feeds fixed synthetic millisecond durations through `record_ms`, so its output is reproducible and illustrative only; it is not a measurement of the example's execution time. The `p50`, `p95`, and `p99` columns are bounded estimates from the fixed logarithmic histogram. Raw observations are not retained, so these are not exact percentiles computed from a stored sample list.

## Development

```sh
moon check --target all
moon test --target all
moon bench --target native
moon fmt --check
```

Issue packets move through `issues/open/`, `issues/polished/`, and `issues/done/`. See `issues/polished/0002-production-roadmap.md` for the production-ready roadmap.

## License

Licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE).

## Versioned native releases

Edit the `version` field in `moon.mod` to the intended SemVer version
(e.g., `0.2.0` to `0.2.1`) and merge that change into `main`.
The release workflow compares the previous and new **version values**, not
just the file modification date. On a version increase it validates
version consistency, builds four native platforms, then creates the
immutable `vX.Y.Z` tag and GitHub Release for the matching commit.
Other changes to `moon.mod` do not publish. Version downgrades fail.

An explicitly pushed `vX.Y.Z` tag remains supported only when the tag
matches `moon.mod`; the workflow never edits source versions or bumps
versions on its own. Publishing requires successful binary builds and
GitHub Actions permission to create a Release.

The native example assets are named `hotpath-report-linux-x86_64`,
`hotpath-report-linux-aarch64`, `hotpath-report-darwin-aarch64`, and
`hotpath-report-windows-x86_64.exe`. The Mooncakes library remains a separate dependency.
