///|
fn main {
  let baseline = @hotpath.Profiler::new()
  baseline.record_ms("parse", 2L)
  baseline.record_ms("parse", 4L)
  baseline.record_ms("parse", 8L)
  baseline.record_ms("parse", 16L)
  baseline.record_ms("layout", 1L)
  baseline.record_ms("layout", 2L)
  baseline.record_ms("layout", 4L)
  baseline.record_ms("layout", 8L)
  baseline.record_ms("render", 3L)
  baseline.record_ms("render", 6L)
  baseline.record_ms("render", 9L)
  baseline.record_ms("render", 12L)

  println("Illustrative synthetic timings only (ms)")
  println(baseline.render_table())

  let candidate = @hotpath.Profiler::new()
  candidate.record_ms("parse", 2L)
  candidate.record_ms("parse", 4L)
  candidate.record_ms("parse", 8L)
  candidate.record_ms("parse", 16L)
  candidate.record_ms("layout", 2L)
  candidate.record_ms("layout", 4L)
  candidate.record_ms("layout", 8L)
  candidate.record_ms("layout", 16L)
  candidate.record_ms("render", 3L)
  candidate.record_ms("render", 6L)
  candidate.record_ms("render", 9L)
  candidate.record_ms("render", 12L)

  let comparison = @hotpath.compare_reports(
    baseline.to_report(),
    candidate.to_report(),
  )
  println(comparison.render_text())
}
