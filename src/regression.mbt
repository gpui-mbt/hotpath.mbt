///|
/// Metric extracted from each row during regression comparison.
#derive(Eq)
pub(all) enum CompareMetric {
  P50
  P95
  P99
  Average
  Total
  Max
}

///|
/// Policy for labels present in only one side of a baseline/candidate pair.
#derive(Eq)
pub(all) enum MissingLabelPolicy {
  Allow
  Warn
  Fail
}

///|
/// Configurable offline regression policy.
///
/// A label is flagged as `Regressed` when its candidate value exceeds baseline
/// by strictly more than `min_absolute_regression` AND its relative increase
/// exceeds `max_relative_regression_pct` percent (evaluated with exact integer
/// cross-multiplication to avoid floating-point drift).
#derive(Eq)
pub(all) struct RegressionPolicy {
  metric : CompareMetric
  max_relative_regression_pct : Int32
  min_absolute_regression : Int64
  min_calls : Int32
  removed_label_policy : MissingLabelPolicy
  added_label_policy : MissingLabelPolicy
  fail_on_diagnostics : Bool
}

///|
/// Sensible default regression policy: compare `p95`, allow up to +10%
/// relative growth, require at least 1 call, fail on removed labels, allow
/// added labels, and refuse to pass when clock/drop/saturation diagnostics fire.
pub fn RegressionPolicy::default() -> RegressionPolicy {
  {
    metric: P95,
    max_relative_regression_pct: 10,
    min_absolute_regression: 0L,
    min_calls: 1,
    removed_label_policy: Fail,
    added_label_policy: Allow,
    fail_on_diagnostics: true,
  }
}

///|
/// Overall outcome of comparing a candidate report against a baseline.
#derive(Eq)
pub(all) enum Verdict {
  Pass
  Fail
  Incomparable
}

///|
/// Per-label outcome inside a `ComparisonReport`.
#derive(Eq)
pub(all) enum LabelStatus {
  Ok
  Regressed
  Improved
  Added
  Removed
  Incomparable(String)
}

///|
/// Per-label diff entry in a `ComparisonReport`.
#derive(Eq)
pub(all) struct LabelDiff {
  label : String
  status : LabelStatus
  baseline_value : Int64?
  candidate_value : Int64?
  delta : Int64?
  delta_pct_x100 : Int64?
  reason : String
}

///|
/// Deterministic offline comparison result between baseline and candidate.
#derive(Eq)
pub(all) struct ComparisonReport {
  verdict : Verdict
  metric : CompareMetric
  unit : TimeUnit
  reasons : Array[String]
  diffs : Array[LabelDiff]
}

///|
fn metric_name(metric : CompareMetric) -> String {
  match metric {
    P50 => "p50"
    P95 => "p95"
    P99 => "p99"
    Average => "average"
    Total => "total"
    Max => "max"
  }
}

///|
fn extract_metric(row : ReportRow, metric : CompareMetric) -> Int64 {
  match metric {
    P50 => row.p50
    P95 => row.p95
    P99 => row.p99
    Average => row.average
    Total => row.total
    Max => row.max
  }
}

///|
fn verdict_name(verdict : Verdict) -> String {
  match verdict {
    Pass => "pass"
    Fail => "fail"
    Incomparable => "incomparable"
  }
}

///|
fn status_name(status : LabelStatus) -> String {
  match status {
    Ok => "ok"
    Regressed => "regressed"
    Improved => "improved"
    Added => "added"
    Removed => "removed"
    Incomparable(_) => "incomparable"
  }
}

///|
fn compute_delta_pct_x100(base : Int64, delta : Int64) -> Int64? {
  if base <= 0L {
    return None
  }
  let abs_delta = if delta < 0L {
    if delta == -9223372036854775808L {
      9223372036854775807L
    } else {
      -delta
    }
  } else {
    delta
  }
  let scaled = if abs_delta <= 922337203685477L {
    abs_delta * 10000L / base
  } else {
    let divisor = base / 10000L
    if divisor <= 0L {
      9223372036854775807L
    } else {
      abs_delta / divisor
    }
  }
  Some(if delta < 0L { -scaled } else { scaled })
}

///|
fn exceeds_relative_threshold(
  base : Int64,
  delta : Int64,
  max_pct : Int32,
) -> Bool {
  if delta <= 0L {
    return false
  }
  if max_pct < 0 {
    return true
  }
  if base <= 0L {
    // Growth from zero baseline is always a relative increase once absolute floor is met.
    return true
  }
  let pct64 = max_pct.to_int64()
  // Check delta * 100 > base * pct64 without overflowing Int64.
  if delta <= 92233720368547758L &&
    (pct64 == 0L || base <= 9223372036854775807L / pct64) {
    delta * 100L > base * pct64
  } else {
    // Fallback division comparison for huge values.
    let allowed = base / 100L * pct64 + base % 100L * pct64 / 100L
    delta > allowed
  }
}

///|
fn format_pct_x100(pct_x100 : Int64) -> String {
  let sign = if pct_x100 > 0L { "+" } else if pct_x100 < 0L { "-" } else { "" }
  let abs_val = if pct_x100 < 0L { -pct_x100 } else { pct_x100 }
  let whole = abs_val / 100L
  let frac = abs_val % 100L
  let pad = if frac < 10L { "0" } else { "" }
  "\{sign}\{whole}.\{pad}\{frac}%"
}

///|
/// Compare a candidate `Report` against a baseline `Report` deterministically
/// offline using `policy`.
///
/// Never reports `Pass` when baseline and candidate are incomparable (schema
/// mismatch, unit mismatch, empty baseline, insufficient calls, or clock /
/// drop / saturation diagnostics when `fail_on_diagnostics` is enabled).
pub fn compare_reports(
  baseline : Report,
  candidate : Report,
  policy~ : RegressionPolicy = RegressionPolicy::default(),
) -> ComparisonReport {
  let reasons : Array[String] = []
  let diffs : Array[LabelDiff] = []

  if baseline.schema_version != REPORT_SCHEMA_VERSION {
    reasons.push(
      "unsupported baseline schema_version: \{baseline.schema_version}",
    )
  }
  if candidate.schema_version != REPORT_SCHEMA_VERSION {
    reasons.push(
      "unsupported candidate schema_version: \{candidate.schema_version}",
    )
  }
  if baseline.unit != candidate.unit {
    reasons.push(
      "unit mismatch: baseline=\{unit_to_string(baseline.unit)}, candidate=\{unit_to_string(candidate.unit)}",
    )
  }
  if policy.fail_on_diagnostics {
    if baseline.diagnostics.invalid_clock_samples > 0 {
      reasons.push(
        "baseline has invalid_clock_samples=\{baseline.diagnostics.invalid_clock_samples}",
      )
    }
    if candidate.diagnostics.invalid_clock_samples > 0 {
      reasons.push(
        "candidate has invalid_clock_samples=\{candidate.diagnostics.invalid_clock_samples}",
      )
    }
    if baseline.diagnostics.dropped_samples > 0 {
      reasons.push(
        "baseline has dropped_samples=\{baseline.diagnostics.dropped_samples}",
      )
    }
    if candidate.diagnostics.dropped_samples > 0 {
      reasons.push(
        "candidate has dropped_samples=\{candidate.diagnostics.dropped_samples}",
      )
    }
  }
  if baseline.rows.length() == 0 {
    reasons.push("baseline report has no measurements")
  }

  if reasons.length() > 0 {
    return {
      verdict: Verdict::Incomparable,
      metric: policy.metric,
      unit: candidate.unit,
      reasons,
      diffs,
    }
  }

  let cand_map : Map[String, ReportRow] = Map::new()
  for row in candidate.rows {
    cand_map[row.label] = row
  }
  let seen_base : Map[String, Bool] = Map::new()

  let mut has_incomparable = false
  let mut has_failure = false

  for base_row in baseline.rows {
    seen_base[base_row.label] = true
    match cand_map.get(base_row.label) {
      None => {
        let reason = "label missing from candidate"
        match policy.removed_label_policy {
          Fail => {
            has_failure = true
            reasons.push("\{base_row.label}: \{reason}")
          }
          Warn => reasons.push("warning: \{base_row.label}: \{reason}")
          Allow => ()
        }
        diffs.push({
          label: base_row.label,
          status: Removed,
          baseline_value: Some(extract_metric(base_row, policy.metric)),
          candidate_value: None,
          delta: None,
          delta_pct_x100: None,
          reason,
        })
      }
      Some(cand_row) => {
        if policy.fail_on_diagnostics &&
          (base_row.total_saturated || cand_row.total_saturated) {
          let reason = "total_saturated is true"
          has_incomparable = true
          reasons.push("\{base_row.label}: \{reason}")
          diffs.push({
            label: base_row.label,
            status: LabelStatus::Incomparable(reason),
            baseline_value: Some(extract_metric(base_row, policy.metric)),
            candidate_value: Some(extract_metric(cand_row, policy.metric)),
            delta: None,
            delta_pct_x100: None,
            reason,
          })
          continue
        }
        if base_row.calls < policy.min_calls ||
          cand_row.calls < policy.min_calls {
          let reason = "insufficient calls (baseline=\{base_row.calls}, candidate=\{cand_row.calls}, min=\{policy.min_calls})"
          has_incomparable = true
          reasons.push("\{base_row.label}: \{reason}")
          diffs.push({
            label: base_row.label,
            status: LabelStatus::Incomparable(reason),
            baseline_value: Some(extract_metric(base_row, policy.metric)),
            candidate_value: Some(extract_metric(cand_row, policy.metric)),
            delta: None,
            delta_pct_x100: None,
            reason,
          })
          continue
        }
        let base_val = extract_metric(base_row, policy.metric)
        let cand_val = extract_metric(cand_row, policy.metric)
        let delta = cand_val - base_val
        let pct_x100 = compute_delta_pct_x100(base_val, delta)

        let regressed = delta > policy.min_absolute_regression &&
          exceeds_relative_threshold(
            base_val,
            delta,
            policy.max_relative_regression_pct,
          )
        let improved = delta < 0L &&
          -delta > policy.min_absolute_regression &&
          exceeds_relative_threshold(
            base_val,
            -delta,
            policy.max_relative_regression_pct,
          )

        if regressed {
          let pct_str = match pct_x100 {
            Some(p) => format_pct_x100(p)
            None => "from 0"
          }
          let reason = "\{metric_name(policy.metric)} regressed: \{base_val} -> \{cand_val} (+\{delta}, \{pct_str} > +\{policy.max_relative_regression_pct}%)"
          has_failure = true
          reasons.push("\{base_row.label}: \{reason}")
          diffs.push({
            label: base_row.label,
            status: Regressed,
            baseline_value: Some(base_val),
            candidate_value: Some(cand_val),
            delta: Some(delta),
            delta_pct_x100: pct_x100,
            reason,
          })
        } else if improved {
          let pct_str = match pct_x100 {
            Some(p) => format_pct_x100(p)
            None => ""
          }
          diffs.push({
            label: base_row.label,
            status: Improved,
            baseline_value: Some(base_val),
            candidate_value: Some(cand_val),
            delta: Some(delta),
            delta_pct_x100: pct_x100,
            reason: "\{metric_name(policy.metric)} improved (\{pct_str})",
          })
        } else {
          diffs.push({
            label: base_row.label,
            status: Ok,
            baseline_value: Some(base_val),
            candidate_value: Some(cand_val),
            delta: Some(delta),
            delta_pct_x100: pct_x100,
            reason: "within budget",
          })
        }
      }
    }
  }

  for cand_row in candidate.rows {
    if !seen_base.contains(cand_row.label) {
      let reason = "new label not present in baseline"
      match policy.added_label_policy {
        Fail => {
          has_failure = true
          reasons.push("\{cand_row.label}: \{reason}")
        }
        Warn => reasons.push("warning: \{cand_row.label}: \{reason}")
        Allow => ()
      }
      diffs.push({
        label: cand_row.label,
        status: Added,
        baseline_value: None,
        candidate_value: Some(extract_metric(cand_row, policy.metric)),
        delta: None,
        delta_pct_x100: None,
        reason,
      })
    }
  }

  let verdict = if has_incomparable {
    Verdict::Incomparable
  } else if has_failure {
    Verdict::Fail
  } else {
    Verdict::Pass
  }

  { verdict, metric: policy.metric, unit: candidate.unit, reasons, diffs, }
}

///|
/// Render a human-readable summary of a `ComparisonReport`.
pub fn ComparisonReport::render_text(self : ComparisonReport) -> String {
  let sb = StringBuilder()
  let unit = unit_to_string(self.unit)
  ignore(
    sb.write_string(
      "hotpath.mbt compare [\{verdict_name(self.verdict)}] metric=\{metric_name(self.metric)} unit=\{unit}\n",
    ),
  )
  for diff in self.diffs {
    let base_s = match diff.baseline_value {
      Some(v) => format_duration(v, self.unit)
      None => "-"
    }
    let cand_s = match diff.candidate_value {
      Some(v) => format_duration(v, self.unit)
      None => "-"
    }
    let pct_s = match diff.delta_pct_x100 {
      Some(p) => format_pct_x100(p)
      None => "-"
    }
    let lbl = escape_report_label(diff.label)
    ignore(
      sb.write_string(
        "  [\{status_name(diff.status)}] \{lbl}: \{base_s} -> \{cand_s} (\{pct_s}) \{diff.reason}\n",
      ),
    )
  }
  if self.reasons.length() > 0 {
    ignore(sb.write_string("reasons:\n"))
    for r in self.reasons {
      ignore(sb.write_string("  - \{r}\n"))
    }
  }
  sb.to_string()
}

///|
/// Render a machine-readable JSON summary of a `ComparisonReport`.
pub fn ComparisonReport::render_json(self : ComparisonReport) -> String {
  let sb = StringBuilder()
  ignore(sb.write_string("{\"verdict\":"))
  write_json_string(sb, verdict_name(self.verdict))
  ignore(sb.write_string(",\"metric\":"))
  write_json_string(sb, metric_name(self.metric))
  ignore(sb.write_string(",\"unit\":"))
  write_json_string(sb, unit_to_string(self.unit))
  ignore(sb.write_string(",\"reasons\":["))
  for i in 0..<self.reasons.length() {
    if i > 0 {
      ignore(sb.write_char(','))
    }
    write_json_string(sb, self.reasons[i])
  }
  ignore(sb.write_string("],\"diffs\":["))
  for i in 0..<self.diffs.length() {
    if i > 0 {
      ignore(sb.write_char(','))
    }
    let d = self.diffs[i]
    ignore(sb.write_string("{\"label\":"))
    write_json_string(sb, d.label)
    ignore(sb.write_string(",\"status\":"))
    write_json_string(sb, status_name(d.status))
    ignore(sb.write_string(",\"baseline\":"))
    match d.baseline_value {
      Some(v) => ignore(sb.write_string(v.to_string()))
      None => ignore(sb.write_string("null"))
    }
    ignore(sb.write_string(",\"candidate\":"))
    match d.candidate_value {
      Some(v) => ignore(sb.write_string(v.to_string()))
      None => ignore(sb.write_string("null"))
    }
    ignore(sb.write_string(",\"delta\":"))
    match d.delta {
      Some(v) => ignore(sb.write_string(v.to_string()))
      None => ignore(sb.write_string("null"))
    }
    ignore(sb.write_string(",\"delta_pct_x100\":"))
    match d.delta_pct_x100 {
      Some(v) => ignore(sb.write_string(v.to_string()))
      None => ignore(sb.write_string("null"))
    }
    ignore(sb.write_string(",\"reason\":"))
    write_json_string(sb, d.reason)
    ignore(sb.write_char('}'))
  }
  ignore(sb.write_string("]}"))
  sb.to_string()
}
