///|
priv suberror DemoError {
  Boom(String)
}

///|
test "profiler enable/disable toggle skips clock and recording" {
  let p = Profiler::new()
  assert_true(p.is_enabled())
  p.set_enabled(false)
  assert_false(p.is_enabled())
  let clock_calls = Ref(0)
  let now = fn() {
    clock_calls.val += 1
    100L
  }
  let v = p.measure_with("skipped", now, fn() { 99 })
  assert_eq(v, 99)
  assert_eq(clock_calls.val, 0)
  p.record_ms("skipped", 50L)
  assert_eq(p.snapshot().length(), 0)
  assert_true(p.get("skipped") == None)

  p.set_enabled(true)
  let v2 = p.measure_with("active", now, fn() { 7 })
  assert_eq(v2, 7)
  assert_eq(clock_calls.val, 2)
  assert_eq(p.get("active").unwrap().calls, 1)
}

///|
test "profiler_ns enable/disable toggle and get" {
  let p = ProfilerNs::new()
  assert_true(p.is_enabled())
  p.set_enabled(false)
  let clock_calls = Ref(0)
  let now = fn() {
    clock_calls.val += 1
    500L
  }
  assert_eq(p.measure_ns_with("off", now, fn() { "ok" }), "ok")
  assert_eq(clock_calls.val, 0)
  p.record_ns("off", 10L)
  assert_true(p.get("off") == None)

  p.set_enabled(true)
  p.record_ns("on", 42L)
  assert_eq(p.get("on").unwrap().total_ns, 42L)
}

///|
test "measure_with_raise and measure_ns_with_raise record duration on error" {
  let p = Profiler::new()
  let tick = Ref(0L)
  let now = fn() {
    let cur = tick.val
    tick.val += 15L
    cur
  }
  let mut caught = ""
  try {
    let _ : Int32 = p.measure_with_raise("fail_ms", now, fn() raise DemoError {
      raise Boom("bad")
    })
  } catch {
    Boom(msg) => caught = msg
  }
  assert_eq(caught, "bad")
  let row = p.get("fail_ms").unwrap()
  assert_eq(row.calls, 1)
  assert_eq(row.total_ms, 15L)

  let pns = ProfilerNs::new()
  let tick_ns = Ref(100L)
  let now_ns = fn() {
    let cur = tick_ns.val
    tick_ns.val += 250L
    cur
  }
  let mut caught_ns = ""
  try {
    let _ : Int32 = pns.measure_ns_with_raise("fail_ns", now_ns, fn() raise DemoError {
      raise Boom("boom_ns")
    })
  } catch {
    Boom(msg) => caught_ns = msg
  }
  assert_eq(caught_ns, "boom_ns")
  let row_ns = pns.get("fail_ns").unwrap()
  assert_eq(row_ns.calls, 1)
  assert_eq(row_ns.total_ns, 250L)
}

///|
test "profiler_ns merge combines aggregates, histograms, saturation, and diagnostics" {
  let left = ProfilerNs::new()
  left.record_ns("shared", 100L)
  left.record_ns("left_only", 50L)
  left.record_ns("bad", -1L) // invalid_clock_samples = 1

  let right = ProfilerNs::new()
  right.record_ns("shared", 900L)
  right.record_ns("right_only", 25L)
  right.record_ns("bad", -5L) // invalid_clock_samples = 1

  left.merge(right)
  assert_eq(left.invalid_clock_samples(), 2)
  let rows = left.snapshot()
  assert_eq(rows.length(), 3)
  assert_eq(rows[0].label, "shared")
  assert_eq(rows[0].calls, 2)
  assert_eq(rows[0].total_ns, 1000L)
  assert_eq(rows[0].min_ns, 100L)
  assert_eq(rows[0].max_ns, 900L)
  assert_eq(rows[1].label, "left_only")
  assert_eq(rows[2].label, "right_only")

  // Saturation propagation on merge
  let sat_a = ProfilerNs::new()
  sat_a.record_ns("big", 9223372036854775800L)
  let sat_b = ProfilerNs::new()
  sat_b.record_ns("big", 100L)
  sat_a.merge(sat_b)
  let big_row = sat_a.get("big").unwrap()
  assert_eq(big_row.total_ns, 9223372036854775807L)
  assert_true(big_row.total_saturated)
}

///|
test "human-readable duration formatters" {
  assert_eq(format_duration_ns(0L), "0ns")
  assert_eq(format_duration_ns(850L), "850ns")
  assert_eq(format_duration_ns(12500L), "12.50us")
  assert_eq(format_duration_ns(4200000L), "4.20ms")
  assert_eq(format_duration_ns(1250000000L), "1.25s")
  assert_eq(format_duration_ms(0L), "0ms")
  assert_eq(format_duration_ms(42L), "42ms")
  assert_eq(format_duration_ms(1050L), "1.05s")
}

///|
test "render_table sorts by total desc and includes percent share and diagnostics" {
  let p = ProfilerNs::new()
  p.record_ns("fast", 1000L)
  p.record_ns("hot", 9000L)
  p.record_ns("bad", -1L)
  let table = p.render_table()
  assert_true(table.contains("hotpath.mbt (ns, 2 labels)"))
  assert_true(table.contains("% total"))
  assert_true(table.contains("90.0%"))
  assert_true(table.contains("10.0%"))
  assert_true(
    table.contains("diagnostics: invalid_clock_samples=1, dropped_samples=0"),
  )

  // InsertionOrder preserves original order ("fast" before "hot")
  let ordered = p.render_table(sort_by=InsertionOrder)
  let lines = ordered.split("\n").collect()
  assert_true(lines[3].contains("fast"))
  assert_true(lines[4].contains("hot"))
}

///|
test "report json round-trip preserves special chars, metadata, and Int64 max" {
  let p = ProfilerNs::new()
  p.record_ns("path\\to\t\"span\"\nline", 9223372036854775807L)
  p.record_ns("path\\to\t\"span\"\nline", 1L)
  p.record_ns("invalid", -1L)
  let report = p.to_report(metadata=[("sha", "abc1234"), ("os", "linux/x86_64")])
  let json = report.to_json_string()
  let parsed = parse_report_json(json)
  assert_true(parsed == Ok(report))
}

///|
test "parse_report_json rejects unsupported schema version and malformed input" {
  let bad_schema = "{\"schema_version\":\"hotpath.report.v99\",\"unit\":\"ms\",\"rows\":[]}"
  assert_true(
    parse_report_json(bad_schema) ==
    Err(UnsupportedSchemaVersion("hotpath.report.v99")),
  )
  let missing_rows = "{\"schema_version\":\"hotpath.report.v1\",\"unit\":\"ms\"}"
  assert_true(parse_report_json(missing_rows) == Err(MissingField("rows")))
  let bad_unit = "{\"schema_version\":\"hotpath.report.v1\",\"unit\":\"sec\",\"rows\":[]}"
  match parse_report_json(bad_unit) {
    Err(InvalidField(_)) => ()
    _ => fail("expected InvalidField for bad unit")
  }
  match parse_report_json("{not json") {
    Err(InvalidJson(_)) => ()
    _ => fail("expected InvalidJson")
  }
}

///|
test "render_prometheus sanitizes prefix and escapes label values" {
  let p = Profiler::new()
  p.record_ms("api\"v1\\get\nfast", 12L)
  let prom = p.render_prometheus(prefix="99-my.app")
  assert_true(
    prom.contains("_99_my_app_calls_total{label=\"api\\\"v1\\\\get\\nfast\"} 1"),
  )
  assert_true(
    prom.contains(
      "_99_my_app_duration_ms_total{label=\"api\\\"v1\\\\get\\nfast\"} 12",
    ),
  )
  assert_true(prom.contains("quantile=\"0.95\""))
  assert_true(prom.contains("_99_my_app_invalid_clock_samples_total 0"))
}

///|
test "compare_reports detects regression, improvement, noise floor, and missing labels" {
  let base = ProfilerNs::new()
  base.record_ns("layout", 1000L)
  base.record_ns("render", 2000L)
  base.record_ns("tiny", 10L)

  // Candidate: layout regresses +50%, render improves -50%, tiny +5ns (within noise floor)
  let cand = ProfilerNs::new()
  cand.record_ns("layout", 1500L)
  cand.record_ns("render", 1000L)
  cand.record_ns("tiny", 15L)

  let policy : RegressionPolicy = {
    ..RegressionPolicy::default(),
    metric: Average,
    max_relative_regression_pct: 10,
    min_absolute_regression: 100L,
  }
  let cmp = compare_reports(base.to_report(), cand.to_report(), policy~)
  assert_true(cmp.verdict == Verdict::Fail)
  assert_eq(cmp.diffs[0].label, "layout")
  assert_true(cmp.diffs[0].status == Regressed)
  assert_eq(cmp.diffs[1].label, "render")
  assert_true(cmp.diffs[1].status == Improved)
  assert_eq(cmp.diffs[2].label, "tiny")
  assert_true(cmp.diffs[2].status == Ok)

  let txt = cmp.render_text()
  assert_true(txt.contains("hotpath.mbt compare [fail]"))
  assert_true(txt.contains("[regressed] layout"))
  let js = cmp.render_json()
  assert_true(js.contains("\"verdict\":\"fail\""))
}

///|
test "compare_reports returns Incomparable on unit mismatch, diagnostics, or low calls" {
  let ms_p = Profiler::new()
  ms_p.record_ms("work", 10L)
  let ns_p = ProfilerNs::new()
  ns_p.record_ns("work", 10L)

  // Unit mismatch
  let cmp_unit = compare_reports(ms_p.to_report(), ns_p.to_report())
  assert_true(cmp_unit.verdict == Verdict::Incomparable)

  // Invalid clock diagnostic in candidate
  let base = ProfilerNs::new()
  base.record_ns("work", 100L)
  let bad_cand = ProfilerNs::new()
  bad_cand.record_ns("work", 100L)
  bad_cand.record_ns("work", -1L)
  let cmp_diag = compare_reports(base.to_report(), bad_cand.to_report())
  assert_true(cmp_diag.verdict == Verdict::Incomparable)

  // Insufficient calls
  let good_cand = ProfilerNs::new()
  good_cand.record_ns("work", 100L)
  let strict_policy : RegressionPolicy = {
    ..RegressionPolicy::default(),
    min_calls: 5,
  }
  let cmp_calls = compare_reports(
    base.to_report(),
    good_cand.to_report(),
    policy=strict_policy,
  )
  assert_true(cmp_calls.verdict == Verdict::Incomparable)

  // Empty baseline is incomparable, never Pass
  let empty_base = ProfilerNs::new()
  let cmp_empty = compare_reports(empty_base.to_report(), good_cand.to_report())
  assert_true(cmp_empty.verdict == Verdict::Incomparable)
}
