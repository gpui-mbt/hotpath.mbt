///|
/// Sort order for human-readable terminal table reports.
#derive(Eq)
pub(all) enum SortBy {
  InsertionOrder
  TotalDesc
  AvgDesc
  P95Desc
  P99Desc
  CallsDesc
  LabelAsc
}

///|
fn format_scaled_2dp(
  whole : Int64,
  rem_scaled_100 : Int64,
  unit : String,
) -> String {
  let frac = if rem_scaled_100 < 0L { 0L } else { rem_scaled_100 }
  let pad = if frac < 10L { "0" } else { "" }
  "\{whole}.\{pad}\{frac}\{unit}"
}

///|
/// Format a nanosecond duration into a compact human-readable string
/// (`ns`, `us`, `ms`, or `s`) using deterministic integer arithmetic.
pub fn format_duration_ns(ns : Int64) -> String {
  if ns < 0L {
    return "0ns"
  }
  if ns < 1000L {
    "\{ns}ns"
  } else if ns < 1000000L {
    let whole = ns / 1000L
    let frac = ns % 1000L / 10L
    format_scaled_2dp(whole, frac, "us")
  } else if ns < 1000000000L {
    let whole = ns / 1000000L
    let frac = ns % 1000000L / 10000L
    format_scaled_2dp(whole, frac, "ms")
  } else {
    let whole = ns / 1000000000L
    let frac = ns % 1000000000L / 10000000L
    format_scaled_2dp(whole, frac, "s")
  }
}

///|
/// Format a millisecond duration into a compact human-readable string
/// (`ms` or `s`) using deterministic integer arithmetic.
pub fn format_duration_ms(ms : Int64) -> String {
  if ms < 0L {
    return "0ms"
  }
  if ms < 1000L {
    "\{ms}ms"
  } else {
    let whole = ms / 1000L
    let frac = ms % 1000L / 10L
    format_scaled_2dp(whole, frac, "s")
  }
}

///|
fn format_duration(value : Int64, unit : TimeUnit) -> String {
  match unit {
    Milliseconds => format_duration_ms(value)
    Nanoseconds => format_duration_ns(value)
  }
}

///|
fn format_percent_share(part : Int64, grand_total : Int64) -> String {
  if grand_total <= 0L || part <= 0L {
    return "0.0%"
  }
  // Compute tenths of a percent without overflowing Int64.
  let tenths = if part <= 9223372036854775L {
    part * 1000L / grand_total
  } else {
    let divisor = grand_total / 1000L
    if divisor <= 0L {
      1000L
    } else {
      part / divisor
    }
  }
  let capped = if tenths > 1000L { 1000L } else { tenths }
  let whole = capped / 10L
  let frac = capped % 10L
  "\{whole}.\{frac}%"
}

///|
fn row_compare(a : ReportRow, b : ReportRow, sort_by : SortBy) -> Int32 {
  match sort_by {
    InsertionOrder => 0
    TotalDesc => b.total.compare(a.total)
    AvgDesc => b.average.compare(a.average)
    P95Desc => b.p95.compare(a.p95)
    P99Desc => b.p99.compare(a.p99)
    CallsDesc => b.calls.compare(a.calls)
    LabelAsc => a.label.compare(b.label)
  }
}

///|
fn sort_rows_stable(
  rows : Array[ReportRow],
  sort_by : SortBy,
) -> Array[ReportRow] {
  let out = rows.copy()
  match sort_by {
    InsertionOrder => return out
    _ => ()
  }
  // Stable insertion sort preserves deterministic tie-breaking by original order.
  for i in 1..<out.length() {
    let key = out[i]
    let mut j = i - 1
    while j >= 0 && row_compare(out[j], key, sort_by) > 0 {
      out[j + 1] = out[j]
      j = j - 1
    }
    out[j + 1] = key
  }
  out
}

///|
fn pad_right(s : String, width : Int32) -> String {
  let len = s.length()
  if len >= width {
    return s
  }
  let sb = StringBuilder()
  ignore(sb.write_string(s))
  for _i in 0..<(width - len) {
    ignore(sb.write_char(' '))
  }
  sb.to_string()
}

///|
fn pad_left(s : String, width : Int32) -> String {
  let len = s.length()
  if len >= width {
    return s
  }
  let sb = StringBuilder()
  for _i in 0..<(width - len) {
    ignore(sb.write_char(' '))
  }
  ignore(sb.write_string(s))
  sb.to_string()
}

///|
fn repeat_char(c : Char, count : Int32) -> String {
  let sb = StringBuilder()
  for _i in 0..<count {
    ignore(sb.write_char(c))
  }
  sb.to_string()
}

///|
/// Render a human-readable, column-aligned ASCII terminal table from a `Report`.
///
/// Defaults to sorting by total time descending so the hottest paths appear
/// first, and includes `% total` share and human-readable duration units.
pub fn Report::render_table(
  self : Report,
  sort_by~ : SortBy = TotalDesc,
) -> String {
  let headers = [
    "label", "calls", "total", "% total", "avg", "min", "p50", "p95", "p99", "max",
  ]
  let sorted = sort_rows_stable(self.rows, sort_by)
  let mut grand_total = 0L
  let mut any_saturated = false
  for row in sorted {
    if row.total_saturated {
      any_saturated = true
    }
    if row.total > INT64_MAX - grand_total {
      grand_total = INT64_MAX
    } else {
      grand_total += row.total
    }
  }

  let table_rows : Array[Array[String]] = []
  for row in sorted {
    let label = escape_report_label(row.label)
    let total_str = format_duration(row.total, self.unit) +
      (if row.total_saturated { "*" } else { "" })
    table_rows.push([
      label,
      row.calls.to_string(),
      total_str,
      format_percent_share(row.total, grand_total),
      format_duration(row.average, self.unit),
      format_duration(row.min, self.unit),
      format_duration(row.p50, self.unit),
      format_duration(row.p95, self.unit),
      format_duration(row.p99, self.unit),
      format_duration(row.max, self.unit),
    ])
  }

  let widths : Array[Int32] = []
  for h in headers {
    widths.push(h.length())
  }
  for cells in table_rows {
    for c in 0..<cells.length() {
      if cells[c].length() > widths[c] {
        widths[c] = cells[c].length()
      }
    }
  }

  let sb = StringBuilder()
  let unit_label = unit_to_string(self.unit)
  ignore(
    sb.write_string("hotpath.mbt (\{unit_label}, \{sorted.length()} labels)\n"),
  )

  // Header line
  for c in 0..<headers.length() {
    if c > 0 {
      ignore(sb.write_string("  "))
    }
    if c == 0 {
      ignore(sb.write_string(pad_right(headers[c], widths[c])))
    } else {
      ignore(sb.write_string(pad_left(headers[c], widths[c])))
    }
  }
  ignore(sb.write_char('\n'))

  // Separator line
  for c in 0..<headers.length() {
    if c > 0 {
      ignore(sb.write_string("  "))
    }
    ignore(sb.write_string(repeat_char('-', widths[c])))
  }
  ignore(sb.write_char('\n'))

  if table_rows.length() == 0 {
    ignore(sb.write_string("(no measurements)\n"))
  } else {
    for cells in table_rows {
      for c in 0..<cells.length() {
        if c > 0 {
          ignore(sb.write_string("  "))
        }
        if c == 0 {
          ignore(sb.write_string(pad_right(cells[c], widths[c])))
        } else {
          ignore(sb.write_string(pad_left(cells[c], widths[c])))
        }
      }
      ignore(sb.write_char('\n'))
    }
  }

  if self.diagnostics.invalid_clock_samples > 0 ||
    self.diagnostics.dropped_samples > 0 ||
    any_saturated {
    ignore(
      sb.write_string(
        "diagnostics: invalid_clock_samples=\{self.diagnostics.invalid_clock_samples}, dropped_samples=\{self.diagnostics.dropped_samples}",
      ),
    )
    if any_saturated {
      ignore(sb.write_string(", *total_saturated=true"))
    }
    ignore(sb.write_char('\n'))
  }

  sb.to_string()
}

///|
/// Render a human-readable, aligned terminal table for a millisecond `Profiler`.
pub fn Profiler::render_table(
  self : Profiler,
  sort_by~ : SortBy = TotalDesc,
) -> String {
  self.to_report().render_table(sort_by~)
}

///|
/// Render a human-readable, aligned terminal table for a nanosecond `ProfilerNs`.
pub fn ProfilerNs::render_table(
  self : ProfilerNs,
  sort_by~ : SortBy = TotalDesc,
) -> String {
  self.to_report().render_table(sort_by~)
}
