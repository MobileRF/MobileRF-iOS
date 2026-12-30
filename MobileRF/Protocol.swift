import Foundation

struct Failure: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}
func check(_ ok: Bool, _ message: String = "数据格式错误") throws {
  if !ok { throw Failure(message) }
}
let profiles = ["OOK 9.6", "OOK 38.4", "2-FSK", "GFSK"]
let powers = [-30, -20, -15, -10, 0, 5, 7, 10]
let codecs = ["PWM", "PPM", "Manchester", "NRZ"]
let formats = ["RGB444", "RGB565", "RGB888", "GRB", "GRB888", "GRB444", "INDEX"]
typealias Bytes = [UInt8]
func le(_ v: Int, _ n: Int = 4) -> Bytes {
  (0..<n).map { UInt8(truncatingIfNeeded: v >> ($0 * 8)) }
}
extension Array where Element == UInt8 {
  func number(_ i: Int, _ n: Int = 4) -> Int {
    self[i..<i + n].reversed().reduce(0) { $0 << 8 | Int($1) }
  }
  var hex: String { map { String(format: "%02X", $0) }.joined() }
  var packed: Bytes {
    var a = Bytes(repeating: 0, count: (count + 7) / 8)
    for (i, b) in enumerated() { a[i / 8] |= b << (7 - i % 8) }
    return a
  }
  func ordered(_ lsb: Bool) -> Bytes {
    guard lsb else { return self }
    return stride(from: 0, to: count, by: 8).flatMap {
      self[$0..<Swift.min(count, $0 + 8)].reversed()
    }
  }
}
func bits(_ x: Int, _ n: Int) -> Bytes { (0..<n).reversed().map { UInt8(x >> $0 & 1) } }
func binary(_ h: String) throws -> Bytes {
  try check((1...128).contains(h.count) && h.allSatisfy { $0.isHexDigit }, "HEX 无效")
  return h.flatMap { bits($0.hexDigitValue!, 4) }
}
func checksum(_ alg: String, _ bytes: ArraySlice<UInt8>) throws -> Int {
  switch alg {
  case "SUM", "SUM8": return Int(bytes.reduce(0, &+))
  case "XOR8": return Int(bytes.reduce(0, ^))
  case "CRC8", "CRC16":
    let big = alg == "CRC16"
    let top = big ? 32768 : 128
    var v = big ? 65535 : 0
    for b in bytes {
      v ^= Int(b) << (big ? 8 : 0)
      for _ in 0..<8 { v = ((v << 1) ^ (v & top == 0 ? 0 : (big ? 0x1021 : 7))) & (top * 2 - 1) }
    }
    return v
  default: throw Failure("未知校验 " + alg)
  }
}
struct Show: Decodable {
  struct Radio: Decodable {
    let frequency: Int, modulation: String, rate: Int?, frameIntervalUs: Int, `repeat`: Int?
  }
  struct Encoding: Decodable {
    let type: String, bitOrder: String?, zero: [Int], one: [Int], stop: [Int]?, periodNs: Int?
  }
  struct Lighting: Decodable {
    let groups: Int, colorFormat: String, brightness: Int?, palette: [String]?
  }
  struct Field: Decodable {
    let type: String, hex: String?, algorithm: String?, bits: Int?, count: Int?, bitsPerGroup: Int?,
      startByte: Int?, length: Int?
  }
  let version: Int, name: String, template: String?, radio: Radio, encoding: Encoding,
    lighting: Lighting, frame: [Field], commands: [String: String]?
  private(set) var raw = "", size = 0, palette = [Int]()
  enum CodingKeys: String, CodingKey {
    case version, name, template, radio, encoding, lighting, frame, commands
  }
  var groups: Int { lighting.groups }
  var khz: Int { radio.frequency / 1000 }
  var interval: Int { radio.frameIntervalUs }
  var profile: Int { profiles.firstIndex(of: radio.modulation) ?? (radio.rate == 38400 ? 1 : 0) }
  var code: Int { codecs.firstIndex(of: encoding.type) ?? -1 }
  var pairs: [[Int]] { [encoding.zero, encoding.one, encoding.stop ?? [0, 0]] }
  var period: Int { encoding.periodNs ?? 0 }
  var lsb: Bool { encoding.bitOrder == "LSB" }
  var stop: Bool { pairs[2][0] > 0 }
  var format: String { lighting.colorFormat }
  var channels: [Int] {
    format.hasSuffix("444") ? [4, 4, 4] : format == "RGB565" ? [5, 6, 5] : [8, 8, 8]
  }
  var width: Int {
    palette.isEmpty ? channels.reduce(0, +) : Int.bitWidth - (palette.count - 1).leadingZeroBitCount
  }

  static func parse(_ text: String) throws -> Show {
    var s = try JSONDecoder().decode(Show.self, from: Data(text.utf8))
    s.raw = text
    try s.validate()
    return s
  }
  private mutating func validate() throws {
    try check(
      version == 1 && (1...80).contains(name.trimmingCharacters(in: .whitespacesAndNewlines).count)
        && !(template ?? name).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "名称或版本无效")
    try check(
      (387000...464000).contains(khz) && radio.frequency % 1000 == 0, "频率应为 387–464 MHz，步进 1 kHz")
    try check(
      ["OOK", "ASK", "2-FSK", "GFSK"].contains(radio.modulation)
        && (radio.rate ?? 9600) == (profile == 1 ? 38400 : 9600), "调制或速率无效")
    try check(
      (1...16).contains(groups) && formats.contains(format)
        && (0...15).contains(lighting.brightness ?? 15), "分区、颜色或亮度无效")
    if format == "INDEX" {
      for entry in lighting.palette ?? [] {
        let h = entry.hasPrefix("#") ? String(entry.dropFirst()) : entry
        try check(h.count == 6 && h.allSatisfy { $0.isHexDigit })
        palette.append(Int(h, radix: 16)!)
      }
      try check((2...256).contains(palette.count) && palette.first == 0, "调色板需以黑色开始")
    }
    try check(
      code >= 0 && ["LSB", "MSB"].contains(encoding.bitOrder ?? "MSB")
        && (0...255).contains(radio.repeat ?? 0) && (3000...500000).contains(interval)
        && (0...30_000_000).contains(period), "编码、间隔或重复次数无效")
    for (i, p) in pairs.enumerated() {
      try check(
        p.count == 2 && ((i == 2 && p == [0, 0]) || p.allSatisfy { (10...15000).contains($0) }),
        "脉宽无效")
      if i < 2 && period > 0 { try check(period / 1000 >= p[0] + 10) }
    }
    let a = encoding.zero
    let b = encoding.one
    try check(
      code < 2 ? a != b && (period == 0 || a[0] != b[0]) : period == 0 && a == b && a[0] == a[1],
      "符号时序错误")
    try check(
      frame.count <= 64 && frame.filter { $0.type == "groupColors" }.count == 1,
      "需要一个 groupColors 字段")
    size = try assemble(Array(repeating: 0, count: groups), 0, nil).0.count
    let duration =
      period > 0 ? (size * period + 500) / 1000 : size * max(a.reduce(0, +), b.reduce(0, +))
    try check(
      size <= 512 && duration + pairs[2].reduce(0, +) <= interval
        && duration + pairs[2][0] <= 200000, "帧过长或帧间隔不足")
    try check((commands?.count ?? 0) <= 16)
    for (key, h) in commands ?? [:] {
      try check(!key.trimmingCharacters(in: .whitespaces).isEmpty)
      _ = try logical(h)
    }
  }
  func logical(_ h: String) throws -> Bytes {
    let src = try binary(h)
    try check(
      src.count == (size + 7) / 8 * 8 && src.dropFirst(size).allSatisfy { $0 == 0 }, "帧长度或填充错误")
    return Array(src.prefix(size))
  }
  func shift(_ i: Int) -> Int { format.hasPrefix("GRB") && i < 2 ? 8 + i * 8 : 16 - i * 8 }
  func quantize(_ rgb: Int) -> Int {
    if !palette.isEmpty {
      func distance(_ v: Int) -> Int {
        var sum = 0
        for s in [0, 8, 16] {
          let d = (rgb >> s & 255) - (v >> s & 255)
          sum += d * d
        }
        return sum
      }
      return palette.indices.min { distance(palette[$0]) < distance(palette[$1]) }!
    }
    var v = 0
    for (i, n) in channels.enumerated() {
      let c = rgb >> shift(i) & 255
      v = (v << n) | ((c * ((1 << n) - 1) + 127) / 255)
    }
    return v
  }
  func unpack(_ v: Int) throws -> Int {
    if !palette.isEmpty {
      try check(palette.indices.contains(v))
      return palette[v]
    }
    var left = width
    var rgb = 0
    for (i, n) in channels.enumerated() {
      left -= n
      let mask = (1 << n) - 1
      rgb |= ((v >> left & mask) * 255 / mask) << shift(i)
    }
    return rgb
  }
  private func assemble(_ colors: [Int], _ counter: Int, _ source: Bytes?) throws -> (Bytes, [Int])
  {
    var out = Bytes()
    var decoded = [Int]()
    for f in frame {
      switch f.type {
      case "constant", "address", "sync", "preamble": out += try binary(f.hex ?? "")
      case "sequence":
        let n = f.bits ?? 8
        try check((1...24).contains(n))
        if let source { out += source[out.count..<out.count + n] } else { out += bits(counter, n) }
      case "groupColors":
        try check((f.count ?? groups) == groups && (f.bitsPerGroup ?? width) == width, "分区位宽不一致")
        for i in 0..<groups {
          if let source {
            let value = source[out.count..<out.count + width]
            decoded.append(try unpack(value.reduce(0) { ($0 << 1) | Int($1) }))
            out += value
          } else {
            out += bits(quantize(colors[i]), width)
          }
        }
      case "checksum":
        let alg = f.algorithm ?? ""
        if alg == "NONE" { continue }
        let data = out.packed
        let start = f.startByte ?? 0
        try check(data.indices.contains(start), "校验起点错误")
        let n = f.length ?? (data.count - start)
        try check(n > 0 && n <= data.count - start, "校验长度错误")
        out += bits(try checksum(alg, data[start..<start + n]), alg == "CRC16" ? 16 : 8)
      default: throw Failure("未知字段 " + f.type)
      }
    }
    return (out, decoded)
  }
  func encode(_ colors: [Int], _ count: Int = 0) throws -> String {
    try check(colors.count == groups)
    return try assemble(colors, count, nil).0.packed.hex
  }
  func decode(_ h: String) throws -> [Int] {
    let src = try logical(h)
    let result = try assemble([], 0, src)
    try check(result.0 == src, "报文校验失败")
    return result.1
  }
  func air(_ h: String) throws -> Bytes { try logical(h).ordered(lsb).packed }
  func start(_ frequency: Int, _ power: Int, _ h: String, command: Bool = false) throws -> Bytes {
    try check((387000...464000).contains(frequency) && powers.indices.contains(power))
    if command { try check(commands?.values.contains(h) == true) } else { _ = try decode(h) }
    var packet: Bytes = [86] + le(frequency) + [UInt8(power), UInt8(profile), UInt8(code)]
    packet += le(size, 2)
    for v in pairs.joined() { packet += le(v, 2) }
    packet += le(period) + le(interval) + [UInt8(command ? 1 : (radio.repeat ?? 0))]
    return packet + (try air(h))
  }
}
