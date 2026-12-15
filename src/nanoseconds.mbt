///|
const INT32_MAX : Int32 = 2147483647

///|
const INT64_MAX : Int64 = 9223372036854775807L

///|
/// Nanosecond-unit aggregate. Percentiles are logarithmic bucket estimates,
/// not exact quantiles. The unit does not imply clock resolution.
#derive(Eq)
pub(all) struct MeasurementNs {
  label : String
  calls : Int32
  total_ns : Int64
  min_ns : Int64
  max_ns : Int64
  average_ns : Int64
  p50_ns : Int64
  p95_ns : Int64
  p99_ns : Int64
  total_saturated : Bool
}

///|
pub extend MeasurementNs with Eq::{equal, not_equal}

///|
struct StateNs {
  label : String
  mut calls : Int32
  mut total : Int64
  mut minimum : Int64
  mut maximum : Int64
  mut saturated : Bool
  buckets : Array[Int32]
}

///|
fn saturating_add_i32(a : Int32, b : Int32) -> Int32 {
  if b <= 0 {
    return a
  }
  if a > INT32_MAX - b {
    INT32_MAX
  } else {
    a + b
  }
}

///|
fn measurement_ns_from_state(entry : StateNs) -> MeasurementNs {
  {
    label: entry.label,
    calls: entry.calls,
    total_ns: entry.total,
    min_ns: entry.minimum,
    max_ns: entry.maximum,
    average_ns: if entry.calls == 0 {
      0L
    } else {
      entry.total / entry.calls.to_int64()
    },
    p50_ns: histogram_percentile(entry.buckets, entry.calls, 50, entry.maximum),
    p95_ns: histogram_percentile(entry.buckets, entry.calls, 95, entry.maximum),
    p99_ns: histogram_percentile(entry.buckets, entry.calls, 99, entry.maximum),
    total_saturated: entry.saturated,
  }
}

///|
/// Explicit high-resolution facade, separate from the unchanged ms API.
/// Callers supply nonnegative monotonic timestamps. No wall clock is assumed.
/// Per-label distribution storage is bounded to 64 counters; raw samples are
/// the caller's responsibility. This profiler is synchronous, not thread-safe.
pub struct ProfilerNs {
  priv mut entries : Array[StateNs]
  priv mut index : Map[String, Int32]
  priv mut invalid_clocks : Int32
  priv mut dropped : Int32
  priv mut enabled : Bool
}

///|
pub fn ProfilerNs::new() -> ProfilerNs {
  {
    entries: [],
    index: Map::new(),
    invalid_clocks: 0,
    dropped: 0,
    enabled: true,
  }
}

///|
/// Enable or disable recording on this profiler.
///
/// When disabled, `measure*` executes the closure directly without reading the
/// clock or updating aggregates, and `record_ns` is a no-op.
pub fn ProfilerNs::set_enabled(self : ProfilerNs, enabled : Bool) -> Unit {
  self.enabled = enabled
}

///|
/// Return whether recording is currently enabled.
pub fn ProfilerNs::is_enabled(self : ProfilerNs) -> Bool {
  self.enabled
}

///|
pub fn ProfilerNs::reset(self : ProfilerNs) -> Unit {
  self.entries = []
  self.index = Map::new()
  self.invalid_clocks = 0
  self.dropped = 0
}

///|
pub fn ProfilerNs::invalid_clock_samples(self : ProfilerNs) -> Int32 {
  self.invalid_clocks
}

///|
pub fn ProfilerNs::dropped_samples(self : ProfilerNs) -> Int32 {
  self.dropped
}

///|
/// Look up the current immutable aggregate for a single label.
pub fn ProfilerNs::get(self : ProfilerNs, label : String) -> MeasurementNs? {
  match self.index.get(label) {
    Some(i) => Some(measurement_ns_from_state(self.entries[i]))
    None => None
  }
}

///|
/// Record a duration. Negative values are rejected. Counts cannot wrap;
/// excess samples are dropped and reported. Totals saturate and flag overflow.
pub fn ProfilerNs::record_ns(
  self : ProfilerNs,
  label : String,
  elapsed_ns : Int64,
) -> Unit {
  if !self.enabled {
    return
  }
  if elapsed_ns < 0L {
    if self.invalid_clocks < INT32_MAX {
      self.invalid_clocks += 1
    }
    return
  }
  let bucket = histogram_bucket(elapsed_ns)
  match self.index.get(label) {
    Some(i) => {
      let entry = self.entries[i]
      if entry.calls == INT32_MAX {
        if self.dropped < INT32_MAX {
          self.dropped += 1
        }
        return
      }
      entry.calls += 1
      if elapsed_ns > INT64_MAX - entry.total {
        entry.total = INT64_MAX
        entry.saturated = true
      } else {
        entry.total += elapsed_ns
      }
      if elapsed_ns < entry.minimum {
        entry.minimum = elapsed_ns
      }
      if elapsed_ns > entry.maximum {
        entry.maximum = elapsed_ns
      }
      entry.buckets[bucket] += 1
    }
    None => {
      let buckets = new_histogram()
      buckets[bucket] = 1
      let pos = self.entries.length()
      self.entries.push({
        label,
        calls: 1,
        total: elapsed_ns,
        minimum: elapsed_ns,
        maximum: elapsed_ns,
        saturated: false,
        buckets,
      })
      self.index[label] = pos
    }
  }
}

///|
/// Merge another nanosecond profiler into this profiler.
///
/// Existing labels keep their original insertion order; labels seen only in
/// `other` are appended in `other`'s insertion order. Diagnostics are combined
/// with saturation; if combining a label's call count would overflow `Int32`,
/// the overflowed samples are counted in `dropped_samples` and that label's
/// existing aggregate is preserved rather than wrapping.
pub fn ProfilerNs::merge(self : ProfilerNs, other : ProfilerNs) -> Unit {
  self.invalid_clocks = saturating_add_i32(
    self.invalid_clocks,
    other.invalid_clocks,
  )
  self.dropped = saturating_add_i32(self.dropped, other.dropped)
  for source in other.entries {
    match self.index.get(source.label) {
      Some(i) => {
        let target = self.entries[i]
        if source.calls > INT32_MAX - target.calls {
          self.dropped = saturating_add_i32(self.dropped, source.calls)
          continue
        }
        target.calls += source.calls
        if source.total > INT64_MAX - target.total {
          target.total = INT64_MAX
          target.saturated = true
        } else {
          target.total += source.total
          if source.saturated {
            target.saturated = true
          }
        }
        if source.minimum < target.minimum {
          target.minimum = source.minimum
        }
        if source.maximum > target.maximum {
          target.maximum = source.maximum
        }
        for bucket in 0..<HISTOGRAM_BUCKETS {
          target.buckets[bucket] = target.buckets[bucket] +
            source.buckets[bucket]
        }
      }
      None => {
        let pos = self.entries.length()
        self.entries.push({
          label: source.label,
          calls: source.calls,
          total: source.total,
          minimum: source.minimum,
          maximum: source.maximum,
          saturated: source.saturated,
          buckets: copy_histogram(source.buckets),
        })
        self.index[source.label] = pos
      }
    }
  }
}

///|
/// Measure with an injected monotonic nanosecond clock. Invalid/backward
/// timestamps omit the timing sample but preserve the closure's return value.
/// Nonnegative ordered timestamps guarantee subtraction cannot overflow.
pub fn[T] ProfilerNs::measure_ns_with(
  self : ProfilerNs,
  label : String,
  now_ns : () -> Int64,
  body : () -> T,
) -> T {
  if !self.enabled {
    return body()
  }
  let started = now_ns()
  let result = body()
  let finished = now_ns()
  if started < 0L || finished < started {
    if self.invalid_clocks < INT32_MAX {
      self.invalid_clocks += 1
    }
  } else {
    self.record_ns(label, finished - started)
  }
  result
}

///|
/// Measure a fallible closure with an injected monotonic nanosecond clock.
///
/// Elapsed time is recorded even when `body` raises an error, and the original
/// error is re-raised unchanged.
pub fn[T, E : Error] ProfilerNs::measure_ns_with_raise(
  self : ProfilerNs,
  label : String,
  now_ns : () -> Int64,
  body : () -> T raise E,
) -> T raise E {
  if !self.enabled {
    return body()
  }
  let started = now_ns()
  try {
    let result = body()
    let finished = now_ns()
    if started < 0L || finished < started {
      if self.invalid_clocks < INT32_MAX {
        self.invalid_clocks += 1
      }
    } else {
      self.record_ns(label, finished - started)
    }
    result
  } catch {
    err => {
      let finished = now_ns()
      if started < 0L || finished < started {
        if self.invalid_clocks < INT32_MAX {
          self.invalid_clocks += 1
        }
      } else {
        self.record_ns(label, finished - started)
      }
      raise err
    }
  }
}

///|
pub fn ProfilerNs::snapshot(self : ProfilerNs) -> Array[MeasurementNs] {
  self.entries.map(measurement_ns_from_state)
}

///|
pub fn ProfilerNs::render_text(self : ProfilerNs) -> String {
  let out = StringBuilder()
  out.write_string(
    "hotpath.mbt ns\nlabel\tcalls\ttotal_ns\tavg_ns\tmin_ns\tmax_ns\tp50_ns\tp95_ns\tp99_ns\ttotal_saturated\n",
  )
  |> ignore
  for row in self.snapshot() {
    let label = escape_report_label(row.label)
    out.write_string(
      "\{label}\t\{row.calls}\t\{row.total_ns}\t\{row.average_ns}\t\{row.min_ns}\t\{row.max_ns}\t\{row.p50_ns}\t\{row.p95_ns}\t\{row.p99_ns}\t\{row.total_saturated}\n",
    )
    |> ignore
  }
  out.to_string()
}
