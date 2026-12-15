///|
/// Explicit schema identifier for versioned machine-readable reports.
pub const REPORT_SCHEMA_VERSION : String = "hotpath.report.v1"

///|
/// Time unit carried by a structured report.
#derive(Eq)
pub(all) enum TimeUnit {
  Milliseconds
  Nanoseconds
}

///|
/// One aggregate row inside a versioned report.
#derive(Eq)
pub(all) struct ReportRow {
  label : String
  calls : Int32
  total : Int64
  min : Int64
  max : Int64
  average : Int64
  p50 : Int64
  p95 : Int64
  p99 : Int64
  total_saturated : Bool
}

///|
/// Diagnostic counters captured alongside a report.
#derive(Eq)
pub(all) struct ReportDiagnostics {
  invalid_clock_samples : Int32
  dropped_samples : Int32
}

///|
/// Versioned, target-neutral report snapshot suitable for JSON export,
/// Prometheus exposition, and offline regression comparisons.
#derive(Eq)
pub(all) struct Report {
  schema_version : String
  unit : TimeUnit
  metadata : Array[(String, String)]
  diagnostics : ReportDiagnostics
  rows : Array[ReportRow]
}

///|
/// Errors returned when decoding or validating a serialized report.
#derive(Eq)
pub(all) enum ReportError {
  InvalidJson(String)
  UnsupportedSchemaVersion(String)
  MissingField(String)
  InvalidField(String)
}

///|
/// Build a versioned report from a millisecond `Profiler`.
pub fn Profiler::to_report(
  self : Profiler,
  metadata~ : Array[(String, String)] = [],
) -> Report {
  let rows : Array[ReportRow] = []
  for row in self.snapshot() {
    rows.push({
      label: row.label,
      calls: row.calls,
      total: row.total_ms,
      min: row.min_ms,
      max: row.max_ms,
      average: row.average_ms,
      p50: row.p50_ms,
      p95: row.p95_ms,
      p99: row.p99_ms,
      total_saturated: false,
    })
  }
  {
    schema_version: REPORT_SCHEMA_VERSION,
    unit: Milliseconds,
    metadata: metadata.copy(),
    diagnostics: { invalid_clock_samples: 0, dropped_samples: 0, },
    rows,
  }
}

///|
/// Build a versioned report from a nanosecond `ProfilerNs`.
pub fn ProfilerNs::to_report(
  self : ProfilerNs,
  metadata~ : Array[(String, String)] = [],
) -> Report {
  let rows : Array[ReportRow] = []
  for row in self.snapshot() {
    rows.push({
      label: row.label,
      calls: row.calls,
      total: row.total_ns,
      min: row.min_ns,
      max: row.max_ns,
      average: row.average_ns,
      p50: row.p50_ns,
      p95: row.p95_ns,
      p99: row.p99_ns,
      total_saturated: row.total_saturated,
    })
  }
  {
    schema_version: REPORT_SCHEMA_VERSION,
    unit: Nanoseconds,
    metadata: metadata.copy(),
    diagnostics: {
      invalid_clock_samples: self.invalid_clock_samples(),
      dropped_samples: self.dropped_samples(),
    },
    rows,
  }
}

///|
fn unit_to_string(unit : TimeUnit) -> String {
  match unit {
    Milliseconds => "ms"
    Nanoseconds => "ns"
  }
}

///|
fn unit_from_string(s : String) -> TimeUnit? {
  if s == "ms" {
    Some(Milliseconds)
  } else if s == "ns" {
    Some(Nanoseconds)
  } else {
    None
  }
}

///|
fn write_hex4(sb : StringBuilder, code : Int32) -> Unit {
  let digits = "0123456789abcdef"
  let d0 = (code >> 12) & 0xf
  let d1 = (code >> 8) & 0xf
  let d2 = (code >> 4) & 0xf
  let d3 = code & 0xf
  ignore(sb.write_string("\\u"))
  ignore(sb.write_char(digits.get_char(d0).unwrap()))
  ignore(sb.write_char(digits.get_char(d1).unwrap()))
  ignore(sb.write_char(digits.get_char(d2).unwrap()))
  ignore(sb.write_char(digits.get_char(d3).unwrap()))
}

///|
fn write_json_string(sb : StringBuilder, s : String) -> Unit {
  ignore(sb.write_char('"'))
  for c in s {
    let code = c.to_int()
    if c == '"' {
      ignore(sb.write_string("\\\""))
    } else if c == '\\' {
      ignore(sb.write_string("\\\\"))
    } else if c == '\b' {
      ignore(sb.write_string("\\b"))
    } else if c == '\f' {
      ignore(sb.write_string("\\f"))
    } else if c == '\n' {
      ignore(sb.write_string("\\n"))
    } else if c == '\r' {
      ignore(sb.write_string("\\r"))
    } else if c == '\t' {
      ignore(sb.write_string("\\t"))
    } else if code < 0x20 {
      write_hex4(sb, code)
    } else {
      ignore(sb.write_char(c))
    }
  }
  ignore(sb.write_char('"'))
}

///|
/// Serialize a `Report` to deterministic JSON.
///
/// All 64-bit integer counters are emitted as exact JSON integers without
/// floating-point conversion.
pub fn Report::to_json_string(self : Report) -> String {
  let sb = StringBuilder()
  ignore(sb.write_string("{\"schema_version\":"))
  write_json_string(sb, self.schema_version)
  ignore(sb.write_string(",\"unit\":"))
  write_json_string(sb, unit_to_string(self.unit))
  ignore(sb.write_string(",\"metadata\":{"))
  for i in 0..<self.metadata.length() {
    if i > 0 {
      ignore(sb.write_char(','))
    }
    let (k, v) = self.metadata[i]
    write_json_string(sb, k)
    ignore(sb.write_char(':'))
    write_json_string(sb, v)
  }
  ignore(sb.write_string("},\"diagnostics\":{\"invalid_clock_samples\":"))
  ignore(sb.write_string(self.diagnostics.invalid_clock_samples.to_string()))
  ignore(sb.write_string(",\"dropped_samples\":"))
  ignore(sb.write_string(self.diagnostics.dropped_samples.to_string()))
  ignore(sb.write_string("},\"rows\":["))
  for i in 0..<self.rows.length() {
    if i > 0 {
      ignore(sb.write_char(','))
    }
    let row = self.rows[i]
    ignore(sb.write_string("{\"label\":"))
    write_json_string(sb, row.label)
    ignore(sb.write_string(",\"calls\":"))
    ignore(sb.write_string(row.calls.to_string()))
    ignore(sb.write_string(",\"total\":"))
    ignore(sb.write_string(row.total.to_string()))
    ignore(sb.write_string(",\"min\":"))
    ignore(sb.write_string(row.min.to_string()))
    ignore(sb.write_string(",\"max\":"))
    ignore(sb.write_string(row.max.to_string()))
    ignore(sb.write_string(",\"average\":"))
    ignore(sb.write_string(row.average.to_string()))
    ignore(sb.write_string(",\"p50\":"))
    ignore(sb.write_string(row.p50.to_string()))
    ignore(sb.write_string(",\"p95\":"))
    ignore(sb.write_string(row.p95.to_string()))
    ignore(sb.write_string(",\"p99\":"))
    ignore(sb.write_string(row.p99.to_string()))
    ignore(sb.write_string(",\"total_saturated\":"))
    ignore(sb.write_string(if row.total_saturated { "true" } else { "false" }))
    ignore(sb.write_char('}'))
  }
  ignore(sb.write_string("]}"))
  sb.to_string()
}

///|
/// Render a millisecond profiler snapshot as a versioned JSON report.
pub fn Profiler::render_json(
  self : Profiler,
  metadata~ : Array[(String, String)] = [],
) -> String {
  self.to_report(metadata~).to_json_string()
}

///|
/// Render a nanosecond profiler snapshot as a versioned JSON report.
pub fn ProfilerNs::render_json(
  self : ProfilerNs,
  metadata~ : Array[(String, String)] = [],
) -> String {
  self.to_report(metadata~).to_json_string()
}

///|
// Minimal lossless-Int64 JSON parser for `hotpath.report.v1`.
priv enum JVal {
  JNull
  JBool(Bool)
  JInt(Int64)
  JStr(String)
  JArr(Array[JVal])
  JObj(Array[(String, JVal)])
}

///|
priv struct JsonReader {
  chars : Array[Char]
  mut pos : Int32
}

///|
fn JsonReader::new(input : String) -> JsonReader {
  let chars : Array[Char] = []
  for c in input {
    chars.push(c)
  }
  { chars, pos: 0, }
}

///|
fn JsonReader::skip_ws(self : JsonReader) -> Unit {
  while self.pos < self.chars.length() {
    let c = self.chars[self.pos]
    if c == ' ' || c == '\t' || c == '\n' || c == '\r' {
      self.pos += 1
    } else {
      break
    }
  }
}

///|
fn JsonReader::peek(self : JsonReader) -> Char? {
  if self.pos < self.chars.length() {
    Some(self.chars[self.pos])
  } else {
    None
  }
}

///|
fn hex_digit_value(c : Char) -> Int32? {
  if c >= '0' && c <= '9' {
    Some(c.to_int() - '0'.to_int())
  } else if c >= 'a' && c <= 'f' {
    Some(10 + c.to_int() - 'a'.to_int())
  } else if c >= 'A' && c <= 'F' {
    Some(10 + c.to_int() - 'A'.to_int())
  } else {
    None
  }
}

///|
fn JsonReader::parse_hex4(self : JsonReader) -> Result[Int32, ReportError] {
  if self.pos + 4 > self.chars.length() {
    return Err(InvalidJson("truncated unicode escape"))
  }
  let mut acc = 0
  for _i in 0..<4 {
    let c = self.chars[self.pos]
    self.pos += 1
    match hex_digit_value(c) {
      Some(v) => acc = (acc << 4) | v
      None => return Err(InvalidJson("invalid hex digit in unicode escape"))
    }
  }
  Ok(acc)
}

///|
fn JsonReader::parse_string(self : JsonReader) -> Result[String, ReportError] {
  self.skip_ws()
  match self.peek() {
    Some('"') => self.pos += 1
    _ => return Err(InvalidJson("expected '\"'"))
  }
  let sb = StringBuilder()
  while self.pos < self.chars.length() {
    let c = self.chars[self.pos]
    self.pos += 1
    if c == '"' {
      return Ok(sb.to_string())
    }
    if c == '\\' {
      if self.pos >= self.chars.length() {
        return Err(InvalidJson("unterminated escape sequence"))
      }
      let esc = self.chars[self.pos]
      self.pos += 1
      match esc {
        '"' => ignore(sb.write_char('"'))
        '\\' => ignore(sb.write_char('\\'))
        '/' => ignore(sb.write_char('/'))
        'b' => ignore(sb.write_char('\b'))
        'f' => ignore(sb.write_char('\f'))
        'n' => ignore(sb.write_char('\n'))
        'r' => ignore(sb.write_char('\r'))
        't' => ignore(sb.write_char('\t'))
        'u' => {
          let code = match self.parse_hex4() {
            Ok(v) => v
            Err(e) => return Err(e)
          }
          if code >= 0xD800 && code <= 0xDBFF {
            // High surrogate must be followed by \uXXXX low surrogate.
            if self.pos + 2 <= self.chars.length() &&
              self.chars[self.pos] == '\\' &&
              self.chars[self.pos + 1] == 'u' {
              self.pos += 2
              let low = match self.parse_hex4() {
                Ok(v) => v
                Err(e) => return Err(e)
              }
              if low >= 0xDC00 && low <= 0xDFFF {
                let cp = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
                match cp.to_char() {
                  Some(ch) => ignore(sb.write_char(ch))
                  None => return Err(InvalidJson("invalid unicode code point"))
                }
              } else {
                return Err(InvalidJson("invalid low surrogate"))
              }
            } else {
              return Err(InvalidJson("unpaired high surrogate"))
            }
          } else {
            match code.to_char() {
              Some(ch) => ignore(sb.write_char(ch))
              None => return Err(InvalidJson("invalid unicode code point"))
            }
          }
        }
        _ => return Err(InvalidJson("invalid escape character"))
      }
    } else if c.to_int() < 0x20 {
      return Err(InvalidJson("unescaped control character in string"))
    } else {
      ignore(sb.write_char(c))
    }
  }
  Err(InvalidJson("unterminated string"))
}

///|
fn JsonReader::parse_int64(self : JsonReader) -> Result[Int64, ReportError] {
  self.skip_ws()
  let mut neg = false
  match self.peek() {
    Some('-') => {
      neg = true
      self.pos += 1
    }
    _ => ()
  }
  let start = self.pos
  let mut acc = 0L
  while self.pos < self.chars.length() {
    let c = self.chars[self.pos]
    if c >= '0' && c <= '9' {
      let digit = (c.to_int() - '0'.to_int()).to_int64()
      if neg {
        if acc < (-9223372036854775808L + digit) / 10L {
          return Err(InvalidJson("integer underflow"))
        }
        acc = acc * 10L - digit
      } else {
        if acc > (9223372036854775807L - digit) / 10L {
          return Err(InvalidJson("integer overflow"))
        }
        acc = acc * 10L + digit
      }
      self.pos += 1
    } else {
      break
    }
  }
  if self.pos == start {
    return Err(InvalidJson("expected integer"))
  }
  match self.peek() {
    Some('.') | Some('e') | Some('E') =>
      return Err(
        InvalidJson("floating-point numbers are not supported in report fields"),
      )
    _ => ()
  }
  Ok(acc)
}

///|
fn JsonReader::expect_literal(
  self : JsonReader,
  lit : String,
) -> Result[Unit, ReportError] {
  for expected in lit {
    if self.pos >= self.chars.length() || self.chars[self.pos] != expected {
      return Err(InvalidJson("unexpected token"))
    }
    self.pos += 1
  }
  Ok(())
}

///|
fn JsonReader::parse_value(self : JsonReader) -> Result[JVal, ReportError] {
  self.skip_ws()
  match self.peek() {
    Some('"') =>
      match self.parse_string() {
        Ok(s) => Ok(JStr(s))
        Err(e) => Err(e)
      }
    Some('{') => {
      self.pos += 1
      self.skip_ws()
      let entries : Array[(String, JVal)] = []
      if self.peek() == Some('}') {
        self.pos += 1
        return Ok(JObj(entries))
      }
      while true {
        let key = match self.parse_string() {
          Ok(k) => k
          Err(e) => return Err(e)
        }
        self.skip_ws()
        match self.peek() {
          Some(':') => self.pos += 1
          _ => return Err(InvalidJson("expected ':'"))
        }
        let val = match self.parse_value() {
          Ok(v) => v
          Err(e) => return Err(e)
        }
        entries.push((key, val))
        self.skip_ws()
        match self.peek() {
          Some(',') => {
            self.pos += 1
            self.skip_ws()
          }
          Some('}') => {
            self.pos += 1
            return Ok(JObj(entries))
          }
          _ => return Err(InvalidJson("expected ',' or '}'"))
        }
      }
      Ok(JObj(entries))
    }
    Some('[') => {
      self.pos += 1
      self.skip_ws()
      let items : Array[JVal] = []
      if self.peek() == Some(']') {
        self.pos += 1
        return Ok(JArr(items))
      }
      while true {
        let val = match self.parse_value() {
          Ok(v) => v
          Err(e) => return Err(e)
        }
        items.push(val)
        self.skip_ws()
        match self.peek() {
          Some(',') => {
            self.pos += 1
            self.skip_ws()
          }
          Some(']') => {
            self.pos += 1
            return Ok(JArr(items))
          }
          _ => return Err(InvalidJson("expected ',' or ']'"))
        }
      }
      Ok(JArr(items))
    }
    Some('t') =>
      match self.expect_literal("true") {
        Ok(_) => Ok(JBool(true))
        Err(e) => Err(e)
      }
    Some('f') =>
      match self.expect_literal("false") {
        Ok(_) => Ok(JBool(false))
        Err(e) => Err(e)
      }
    Some('n') =>
      match self.expect_literal("null") {
        Ok(_) => Ok(JNull)
        Err(e) => Err(e)
      }
    Some(c) if c == '-' || (c >= '0' && c <= '9') =>
      match self.parse_int64() {
        Ok(v) => Ok(JInt(v))
        Err(e) => Err(e)
      }
    _ => Err(InvalidJson("unexpected character"))
  }
}

///|
fn obj_get(entries : Array[(String, JVal)], key : String) -> JVal? {
  for pair in entries {
    let (k, v) = pair
    if k == key {
      return Some(v)
    }
  }
  None
}

///|
fn require_string(
  entries : Array[(String, JVal)],
  key : String,
) -> Result[String, ReportError] {
  match obj_get(entries, key) {
    Some(JStr(s)) => Ok(s)
    Some(_) => Err(InvalidField("\{key} must be a string"))
    None => Err(MissingField(key))
  }
}

///|
fn require_i64(
  entries : Array[(String, JVal)],
  key : String,
) -> Result[Int64, ReportError] {
  match obj_get(entries, key) {
    Some(JInt(v)) => Ok(v)
    Some(_) => Err(InvalidField("\{key} must be an integer"))
    None => Err(MissingField(key))
  }
}

///|
fn require_nonneg_i32(
  entries : Array[(String, JVal)],
  key : String,
) -> Result[Int32, ReportError] {
  match require_i64(entries, key) {
    Ok(v) =>
      if v < 0L || v > 2147483647L {
        Err(InvalidField("\{key} out of Int32 range"))
      } else {
        Ok(v.to_int())
      }
    Err(e) => Err(e)
  }
}

///|
fn require_bool(
  entries : Array[(String, JVal)],
  key : String,
) -> Result[Bool, ReportError] {
  match obj_get(entries, key) {
    Some(JBool(b)) => Ok(b)
    Some(_) => Err(InvalidField("\{key} must be a boolean"))
    None => Err(MissingField(key))
  }
}

///|
/// Parse and validate a versioned JSON report produced by `Report::to_json_string`.
///
/// Rejects malformed JSON, unsupported schema versions, invalid units, and
/// missing or mistyped required fields cleanly.
pub fn parse_report_json(input : String) -> Result[Report, ReportError] {
  let reader = JsonReader::new(input)
  let root = match reader.parse_value() {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  reader.skip_ws()
  if reader.pos != reader.chars.length() {
    return Err(InvalidJson("trailing characters after JSON value"))
  }
  let entries = match root {
    JObj(e) => e
    _ => return Err(InvalidField("root must be a JSON object"))
  }
  let schema_version = match require_string(entries, "schema_version") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  if schema_version != REPORT_SCHEMA_VERSION {
    return Err(UnsupportedSchemaVersion(schema_version))
  }
  let unit_str = match require_string(entries, "unit") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let unit = match unit_from_string(unit_str) {
    Some(u) => u
    None => return Err(InvalidField("unsupported unit: \{unit_str}"))
  }
  let metadata : Array[(String, String)] = []
  match obj_get(entries, "metadata") {
    Some(JObj(meta_entries)) =>
      for pair in meta_entries {
        let (k, v) = pair
        match v {
          JStr(s) => metadata.push((k, s))
          _ => return Err(InvalidField("metadata values must be strings"))
        }
      }
    Some(_) => return Err(InvalidField("metadata must be an object"))
    None => ()
  }
  let diagnostics : ReportDiagnostics = match obj_get(entries, "diagnostics") {
    Some(JObj(diag_entries)) => {
      let invalid_clock_samples = match
        require_nonneg_i32(diag_entries, "invalid_clock_samples") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let dropped_samples = match
        require_nonneg_i32(diag_entries, "dropped_samples") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      { invalid_clock_samples, dropped_samples, }
    }
    Some(_) => return Err(InvalidField("diagnostics must be an object"))
    None => { invalid_clock_samples: 0, dropped_samples: 0, }
  }
  let raw_rows = match obj_get(entries, "rows") {
    Some(JArr(arr)) => arr
    Some(_) => return Err(InvalidField("rows must be an array"))
    None => return Err(MissingField("rows"))
  }
  let rows : Array[ReportRow] = []
  for item in raw_rows {
    let row_entries = match item {
      JObj(e) => e
      _ => return Err(InvalidField("row must be an object"))
    }
    let label = match require_string(row_entries, "label") {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let calls = match require_nonneg_i32(row_entries, "calls") {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let total = match require_i64(row_entries, "total") {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let min = match require_i64(row_entries, "min") {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let max = match require_i64(row_entries, "max") {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let average = match require_i64(row_entries, "average") {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let p50 = match require_i64(row_entries, "p50") {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let p95 = match require_i64(row_entries, "p95") {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let p99 = match require_i64(row_entries, "p99") {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let total_saturated = match obj_get(row_entries, "total_saturated") {
      Some(_) =>
        match require_bool(row_entries, "total_saturated") {
          Ok(v) => v
          Err(e) => return Err(e)
        }
      None => false
    }
    rows.push({
      label,
      calls,
      total,
      min,
      max,
      average,
      p50,
      p95,
      p99,
      total_saturated,
    })
  }
  Ok({ schema_version, unit, metadata, diagnostics, rows, })
}

///|
fn sanitize_prometheus_prefix(prefix : String) -> String {
  let sb = StringBuilder()
  let mut first = true
  for c in prefix {
    let is_alpha = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
    let is_digit = c >= '0' && c <= '9'
    let valid = if first {
      is_alpha || c == '_' || c == ':'
    } else {
      is_alpha || is_digit || c == '_' || c == ':'
    }
    if valid {
      ignore(sb.write_char(c))
    } else if first && is_digit {
      ignore(sb.write_char('_'))
      ignore(sb.write_char(c))
    } else {
      ignore(sb.write_char('_'))
    }
    first = false
  }
  let out = sb.to_string()
  if out.length() == 0 {
    "hotpath"
  } else {
    out
  }
}

///|
fn escape_prometheus_label_value(value : String) -> String {
  let sb = StringBuilder()
  for c in value {
    if c == '\\' {
      ignore(sb.write_string("\\\\"))
    } else if c == '"' {
      ignore(sb.write_string("\\\""))
    } else if c == '\n' {
      ignore(sb.write_string("\\n"))
    } else {
      ignore(sb.write_char(c))
    }
  }
  sb.to_string()
}

///|
/// Render a `Report` in Prometheus text exposition format (version 0.0.4).
///
/// Metric names are deterministically sanitized to valid Prometheus identifiers
/// and label values escape `\`, `"`, and `\n`.
pub fn Report::render_prometheus(
  self : Report,
  prefix~ : String = "hotpath",
) -> String {
  let p = sanitize_prometheus_prefix(prefix)
  let unit = unit_to_string(self.unit)
  let sb = StringBuilder()

  ignore(
    sb.write_string(
      "# HELP \{p}_calls_total Total number of recorded calls per label.\n",
    ),
  )
  ignore(sb.write_string("# TYPE \{p}_calls_total counter\n"))
  for row in self.rows {
    let lbl = escape_prometheus_label_value(row.label)
    ignore(sb.write_string("\{p}_calls_total{label=\"\{lbl}\"} \{row.calls}\n"))
  }

  ignore(
    sb.write_string(
      "# HELP \{p}_duration_\{unit}_total Total elapsed duration in \{unit} per label.\n",
    ),
  )
  ignore(sb.write_string("# TYPE \{p}_duration_\{unit}_total counter\n"))
  for row in self.rows {
    let lbl = escape_prometheus_label_value(row.label)
    ignore(
      sb.write_string(
        "\{p}_duration_\{unit}_total{label=\"\{lbl}\"} \{row.total}\n",
      ),
    )
  }

  ignore(
    sb.write_string(
      "# HELP \{p}_duration_\{unit}_summary Bounded duration statistics in \{unit} per label.\n",
    ),
  )
  ignore(sb.write_string("# TYPE \{p}_duration_\{unit}_summary gauge\n"))
  for row in self.rows {
    let lbl = escape_prometheus_label_value(row.label)
    ignore(
      sb.write_string(
        "\{p}_duration_\{unit}_summary{label=\"\{lbl}\",stat=\"min\"} \{row.min}\n",
      ),
    )
    ignore(
      sb.write_string(
        "\{p}_duration_\{unit}_summary{label=\"\{lbl}\",stat=\"avg\"} \{row.average}\n",
      ),
    )
    ignore(
      sb.write_string(
        "\{p}_duration_\{unit}_summary{label=\"\{lbl}\",stat=\"max\"} \{row.max}\n",
      ),
    )
    ignore(
      sb.write_string(
        "\{p}_duration_\{unit}_summary{label=\"\{lbl}\",quantile=\"0.5\"} \{row.p50}\n",
      ),
    )
    ignore(
      sb.write_string(
        "\{p}_duration_\{unit}_summary{label=\"\{lbl}\",quantile=\"0.95\"} \{row.p95}\n",
      ),
    )
    ignore(
      sb.write_string(
        "\{p}_duration_\{unit}_summary{label=\"\{lbl}\",quantile=\"0.99\"} \{row.p99}\n",
      ),
    )
  }

  ignore(
    sb.write_string(
      "# HELP \{p}_invalid_clock_samples_total Number of samples omitted due to invalid or backward clocks.\n",
    ),
  )
  ignore(sb.write_string("# TYPE \{p}_invalid_clock_samples_total counter\n"))
  ignore(
    sb.write_string(
      "\{p}_invalid_clock_samples_total \{self.diagnostics.invalid_clock_samples}\n",
    ),
  )

  ignore(
    sb.write_string(
      "# HELP \{p}_dropped_samples_total Number of samples dropped due to call-count overflow.\n",
    ),
  )
  ignore(sb.write_string("# TYPE \{p}_dropped_samples_total counter\n"))
  ignore(
    sb.write_string(
      "\{p}_dropped_samples_total \{self.diagnostics.dropped_samples}\n",
    ),
  )

  sb.to_string()
}

///|
/// Render a millisecond profiler snapshot in Prometheus text exposition format.
pub fn Profiler::render_prometheus(
  self : Profiler,
  prefix~ : String = "hotpath",
) -> String {
  self.to_report().render_prometheus(prefix~)
}

///|
/// Render a nanosecond profiler snapshot in Prometheus text exposition format.
pub fn ProfilerNs::render_prometheus(
  self : ProfilerNs,
  prefix~ : String = "hotpath",
) -> String {
  self.to_report().render_prometheus(prefix~)
}
