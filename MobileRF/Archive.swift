import Foundation

struct Mark {
  let us: Int, hex: String
}
struct Trace {
  var readings = [String]()
  var wave = [Int](), edges = 0, gaps = 0, frames = 0, hex = "", signal = -127, loss = 0
  var hint: String {
    let widths = wave.map { abs($0) }.filter { (20...2500).contains($0) }.sorted()
    guard widths.count >= 20 else { return "等待更多脉冲" }
    let unit = widths[widths.count / 5]
    func binary(_ a: [Int]) -> String {
      a.prefix(32).map { abs($0) * 2 > unit * 3 ? "1" : "0" }.joined()
    }
    let chips = wave.flatMap {
      Array(repeating: $0 > 0 ? 1 : 0, count: abs($0) * 2 > unit * 3 ? 2 : 1)
    }
    var man = ""
    var errors = Int.max
    for offset in 0...1 {
      var line = ""
      var bad = 0
      for i in stride(from: offset, to: chips.count - 1, by: 2) {
        if chips[i] == chips[i + 1] {
          line += "?"
          bad += 1
        } else {
          line += String(chips[i])
        }
      }
      if bad < errors {
        man = line
        errors = bad
      }
    }
    return "估计短脉冲 \(unit) μs\nPWM  " + binary(wave.filter { $0 > 0 }) + "\nPPM  "
      + binary(wave.filter { $0 < 0 }) + "\n曼彻斯特  " + man.prefix(32)
  }
}
func expand(_ data: Bytes) throws -> Bytes {
  if data.first == 80 { return data }
  try check(data.count > 4 && data.first == 68)
  var out: Bytes = [80, data[1], data[2], data[3]]
  var i = 4
  while i < data.count {
    let x = data[i]
    i += 1
    if x == 0 {
      try check(i + 1 < data.count)
      out += data[i...i + 1]
      i += 2
    } else {
      out += [x & 127, x & 128]
    }
  }
  return out
}
final class Pulses {
  let spec: Show
  var trace = Trace()
  private var last = -1, time = 0, start = 0, high = 0, half = -1, stream = Bytes()
  private var state = [Int32](repeating: 0, count: Int(MRF_WORDS))
  private let fsk: Bool
  private let rawOnly: Bool
  init(_ spec: Show, _ profile: String = "", rawOnly: Bool = false) {
    self.rawOnly = rawOnly
    self.spec = spec
    fsk = profile.uppercased().contains("FSK")
  }

  func sensors(_ packet: Bytes? = nil) {
    if rawOnly { return }
    if packet == nil && state[0] == 0 { return }
    let result: UnsafeMutablePointer<CChar>?
    if let packet {
      result = mrf_feed(&state, packet, Int32(packet.count), fsk ? 1 : 0)
    } else {
      result = mrf_feed(&state, nil, 0, fsk ? 1 : 0)
    }
    guard let result else { return }
    defer { free(result) }
    for line in String(cString: result).split(separator: "\n") {
      guard let o = try? object(String(line)), let model = o["model"] as? String else { continue }
      let fields = o.keys.sorted().filter { $0 != "model" }.map { key -> String in
        let v = String(describing: o[key]!)
        switch key {
        case "temperature_C": return "温度 \(v) °C"
        case "humidity": return "湿度 \(v)%"
        case "channel": return "频道 \(v)"
        case "battery_ok": return v == "1" ? "电池正常" : "低电量"
        default: return "\(key) \(v)"
        }
      }
      let text = model + "\n" + fields.joined(separator: "  ·  ")
      trace.readings.removeAll { $0 == text }
      trace.readings.insert(text, at: 0)
      if trace.readings.count > 20 { trace.readings.removeLast() }
    }
  }

  func reset() {
    stream.removeAll(keepingCapacity: true)
    high = 0
    half = -1
  }
  private func finish() -> Mark? {
    defer { reset() }
    let h = stream.ordered(spec.lsb).packed.hex
    guard stream.count == spec.size, (try? spec.decode(h)) != nil else { return nil }
    trace.hex = h
    trace.frames += 1
    return Mark(us: start, hex: h)
  }
  func edge(_ width: Int, _ t: Int) -> Mark? {
    let d = abs(width)
    let end = stream.count == spec.size
    func stop() -> Mark? {
      let p = spec.pairs[2]
      if abs(high - p[0]) <= p[0] / 4 && d >= p[1] / 2 { return finish() }
      reset()
      return nil
    }
    if spec.code < 2 {
      if width > 0 {
        if high != 0 { reset() }
        high = d
        return nil
      }
      guard high > 0 else { return nil }
      if end { return stop() }
      let a = high
      high = 0
      var best = Int.max
      var value: UInt8?
      for i in 0...1 {
        let p = spec.pairs[i]
        let total = spec.period == 0 ? p[0] + p[1] : (spec.period + 500) / 1000
        let diff = abs(a - p[0])
        let extra =
          stream.count + 1 == spec.size && !spec.stop ? max(0, total - a - d) : abs(a + d - total)
        if diff <= max(6, p[0] * 45 / 100) && extra <= total * 16 / 100 && 2 * diff + extra < best {
          best = 2 * diff + extra
          value = UInt8(i)
        }
      }
      guard let value else {
        reset()
        return nil
      }
      if stream.isEmpty { start = t - a }
      stream.append(value)
    } else {
      let man = spec.code == 2
      let level = width > 0 ? 1 : 0
      let tick = spec.encoding.zero[0] * (man ? 1 : 2)
      let remaining = (spec.size - stream.count) * (man ? 2 : 1) - (half >= 0 ? 1 : 0)
      let n = min((d + tick / 2) / tick, remaining)
      let residual = d - n * tick
      if n > 0 && (abs(residual) <= tick / 3 || n == remaining && residual >= 0) {
        for i in 0..<n {
          if man && half < 0 {
            half = level
            continue
          }
          if half == level {
            reset()
            return nil
          }
          if stream.isEmpty { start = t + (i - (man ? 1 : 0)) * tick }
          stream.append(UInt8(man ? half : level))
          half = -1
        }
      } else if !end {
        reset()
        return nil
      }
      if stream.count == spec.size && spec.stop {
        if level == 1 { high = residual } else if high != 0 { return stop() }
      }
    }
    return stream.count == spec.size && !spec.stop ? finish() : nil
  }
  func block(_ p: Bytes, _ at: Int) throws -> [Mark] {
    try check(p.count >= 6 && p.count <= 65536 && p.count % 2 == 0 && p[0] == 80)
    let seq = p.number(1, 2)
    if last >= 0 && seq != (last + 1) & 65535 {
      reset()
      sensors()
      last = -1
      trace.gaps += 1
    }
    let words = stride(from: 4, to: p.count, by: 2).map { p.number($0, 2) }
    if last < 0 { time = max(time, at - words.reduce(0) { $0 + ($1 & 32767) }) }
    sensors(p)
    last = seq
    trace.signal = Int(Int8(bitPattern: p[3]))
    var marks = [Mark]()
    for w in words {
      let d = w & 32767
      if d == 0 { continue }
      let v = w >= 32768 ? d : -d
      trace.edges += 1
      trace.wave.append(v)
      if !rawOnly, let m = edge(v, time) { marks.append(m) }
      time += d
    }
    if trace.wave.count > 120 { trace.wave.removeFirst(trace.wave.count - 120) }
    return marks
  }
}
typealias JSON = [String: Any]
func json(_ object: Any, pretty: Bool = false) throws -> String {
  String(
    decoding: try JSONSerialization.data(
      withJSONObject: object, options: pretty ? [.prettyPrinted, .sortedKeys] : []), as: UTF8.self)
}
func object(_ text: String) throws -> JSON {
  guard let obj = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? JSON else {
    throw Failure("需要 JSON 对象")
  }
  return obj
}
let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
final class Capture {
  let url: URL, file: FileHandle, reader: Pulses
  let origin = ProcessInfo.processInfo.systemUptime
  var last = -150
  init(_ spec: Show, _ khz: Int, _ profile: Int, _ gate: Int, lock: SignalLock? = nil, lightState: String = "unsure") throws {
    reader = Pulses(spec, profiles[profile], rawOnly: lock != nil)
    url = documents.appendingPathComponent(
      "MobileRF-" + Date.now.formatted(.iso8601).replacingOccurrences(of: ":", with: "-") + "-"
        + UUID().uuidString.prefix(4) + ".jsonl")
    var header: JSON = [
      "model": "MobileRF-v2", "khz": khz,
      "profile": profiles[profile], "gate_dbm": gate, "lost_edges": 0,
    ]
    if let lock {
      header["capture"] = "unknown_lightstick"
      header["light_state"] = lightState
      header["scan_dbm"] = lock.dbm
      header["attenuation_db"] = lock.attenuation
      header["gate_scope"] = "acquisition"
    } else { header["protocol"] = try object(spec.raw) }
    try (json(header) + "\n").write(to: url, atomically: true, encoding: .utf8)
    file = try FileHandle(forWritingTo: url)
    try file.seekToEnd()
  }
  private var receivedAt: Double?
  func idle(_ now: Double) -> Trace? {
    guard let at = receivedAt, now - at >= 0.25 else { return nil }
    receivedAt = nil
    reader.sensors()
    return reader.trace
  }
  func push(_ data: Bytes, _ now: Double) throws -> Trace? {
    receivedAt = now
    let at = Int((now - origin) * 1000)
    let p = try expand(data)
    var row = "{\"t_ms\":\(at),\"p\":\"\(Data(p).base64EncodedString())\"}\n"
    for m in try reader.block(p, at * 1000) {
      row +=
        "{\"model\":\"MobileRF-frame\",\"hex\":\"\(m.hex)\",\"stop_bit\":\(reader.spec.stop ? 1:0),\"start_us\":\(m.us),\"last_us\":\(m.us),\"frames\":1}\n"
    }
    try file.write(contentsOf: Data(row.utf8))
    if at - last < 150 { return nil }
    last = at
    return reader.trace
  }
  var writeFailed = false
  func attenuation(_ now: Double, _ db: Int, _ previousRSSI: Int) throws {
    let row: JSON = ["model": "MobileRF-gain", "attenuation_db": db, "before_dbm": previousRSSI,
                     "t_ms": Int((now - origin)*1000)]
    try file.write(contentsOf: Data((try json(row) + "\n").utf8))
  }
  func observe(_ now: Double, _ event: String, _ value: String = "") throws {
    let row: JSON = ["model": "MobileRF-observation", "event": event, "value": value, "t_ms": Int((now - origin)*1000)]
    try file.write(contentsOf: Data((try json(row) + "\n").utf8))
  }
  func lost(_ n: Int) throws {
    if n > reader.trace.loss {
      reader.trace.loss = n
      try file.write(contentsOf: Data("{\"lost_edges\":\(n)}\n".utf8))
    }
  }
}
struct Recording {
  var lightOff = [Int]()
  var observations = [String]()
  var rawOnly = false
  var spec: Show, khz: Int, profile = "", marks = [Mark](), windows = [(Int, Trace)](),
    trace = Trace()
  static func load(_ url: URL, _ legacy: Show, _ override: Show? = nil) throws -> Recording {
    var r = Recording(spec: override ?? legacy, khz: (override ?? legacy).khz)
    var reader = Pulses(r.spec)
    var last = -300
    var step = 300
    var prev = 0
    var base = 0
    var header = false
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    var buffer = Data()
    while true {
      let chunk = try file.read(upToCount: 65536) ?? Data()
      buffer.append(chunk)
      if chunk.isEmpty { buffer.append(10) }
      while let end = buffer.firstIndex(of: 10) {
        let line = buffer[..<end]
        buffer.removeSubrange(...end)
        if line.allSatisfy({ $0 <= 32 }) { continue }
        guard var o = try JSONSerialization.jsonObject(with: line) as? JSON else {
          throw Failure("档案行错误")
        }
        if let raw = o["raw"] as? String { o = try object(raw) }
        let model = o["model"] as? String ?? ""
        if ["MobileRF-v1", "MobileRF-v2"].contains(model) {
          try check(!header && r.marks.isEmpty && r.windows.isEmpty)
          header = true
          if override == nil, let doc = o["protocol"] {
            r.spec = try Show.parse(json(doc, pretty: true))
          }
          r.khz = o["khz"] as? Int ?? r.spec.khz
          try check(receiveBand(r.khz))
          r.profile = o["profile"] as? String ?? ""
          r.rawOnly = override == nil && o["capture"] as? String == "unknown_lightstick"
          reader = Pulses(r.spec, r.profile, rawOnly: r.rawOnly)
        }
        if model == "MobileRF-observation", o["event"] as? String == "light_off",
           let ms = o["t_ms"] as? Int, (0...604800000).contains(ms), r.lightOff.count < 1000 {
          r.lightOff.append(ms)
        }
        if model == "MobileRF-observation", let ms = o["t_ms"] as? Int,
           (0...604800000).contains(ms), r.observations.count < 1000, let value = o["value"] as? String {
          let time = "\(Double(ms)/1000) 秒 · "
          if o["event"] as? String == "color" && colorChoices.contains(value) { r.observations.append(time + value) }
          if o["event"] as? String == "nearby" && neighborChoices.contains(value) { r.observations.append(time + "周围" + value) }
        }
        if let loss = o["lost_edges"] as? Int { reader.trace.loss = loss }
        if let b = o["p"] as? String, let at = o["t_ms"] as? Int {
          guard let data = Data(base64Encoded: b), (0...604_800_000).contains(at) else {
            throw Failure("脉冲数据错误")
          }
          let frames = try reader.block(Bytes(data), at * 1000)
          if override != nil {
            r.marks += frames
            try check(r.marks.count <= 500000)
          }
          if at - last >= step {
            last = at
            r.windows.append((at, reader.trace))
            if r.windows.count >= 1200 {
              r.windows = stride(from: 0, to: r.windows.count, by: 2).map { r.windows[$0] }
              step *= 2
            }
          }
        }
        guard !r.rawOnly, override == nil, ["MobileRF-frame", "Lightstick-PWM81"].contains(model) else {
          continue
        }
        let h = (o["hex"] as? String ?? "").uppercased()
        let a = o["start_us"] as? Int ?? -1
        let b = o["last_us"] as? Int ?? a
        let n = o["frames"] as? Int ?? 1
        try check(
          a >= 0 && b >= a && b <= 604_800_000_000 && (1...10000).contains(n)
            && r.marks.count + n <= 500000 && (o["stop_bit"] as? Int ?? 0) == (r.spec.stop ? 1 : 0),
          "档案时间或结束位错误")
        _ = try r.spec.decode(h)
        if a < prev { base += prev + r.spec.interval - a }
        for i in 0..<n { r.marks.append(Mark(us: base + a + (b - a) * i / max(1, n - 1), hex: h)) }
        prev = b
      }
      try check(buffer.count <= 4_194_304, "档案行过长")
      if chunk.isEmpty { break }
    }
    reader.sensors()
    r.trace = reader.trace
    try check(header || !r.marks.isEmpty || !r.windows.isEmpty, "没有可读取的帧或脉冲")
    return r
  }
}
