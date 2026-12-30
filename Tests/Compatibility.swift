import XCTest

@testable import MobileRF

final class Compatibility: XCTestCase {
  func testFieldRecording() throws {
    let base = try Show.parse(String(contentsOf: asset("dongguan", "json"), encoding: .utf8))
    let sample = try Recording.load(asset("redgreen", "jsonl"), base)
    XCTAssertEqual(sample.marks.count, 286)
    for m in sample.marks {
      XCTAssertEqual(try base.encode(base.decode(m.hex)), m.hex)
      let data = try base.start(base.khz, 0, m.hex)
      XCTAssertEqual(data.count, 41)
      XCTAssertEqual(data.number(8, 2), 80)
      XCTAssertEqual(data.number(22), 421175)
      XCTAssertEqual(Bytes(data.dropFirst(31)).hex, m.hex)
    }
    for i in powers.indices {
      XCTAssertEqual(try base.start(base.khz, i, sample.marks[0].hex)[5], UInt8(i))
    }
    XCTAssertEqual(try dial("433.920"), 433920)
    XCTAssertThrowsError(try dial("433.9201"))
    XCTAssertThrowsError(try base.decode("550F00F00F00F0000000"))
    XCTAssertEqual(try expand([68, 1, 0, 160, 131, 0, 100, 1]), [80, 1, 0, 160, 3, 128, 100, 1])
    XCTAssertThrowsError(try expand([68, 1, 0, 160, 0]))
    XCTAssertEqual(try checksum("CRC8", Bytes("123456789".utf8)[...]), 244)
    XCTAssertEqual(try checksum("CRC16", Bytes("123456789".utf8)[...]), 0x29b1)
  }
  func testCombinations() throws {
    let raw = try String(contentsOf: asset("dongguan", "json"), encoding: .utf8)
    var tested = 0
    for (index, format) in formats.enumerated() {
      for (code, kind) in codecs.enumerated() {
        for order in ["MSB", "LSB"] {
          let groups = [1, 3, 6, 8, 16, 2, 5][index]
          var doc = try object(raw)
          doc["lighting"] =
            [
              "groups": groups, "colorFormat": format,
              "palette": ["000000", "ff0000", "00ff00", "0000ff"],
            ] as JSON
          doc["radio"] =
            [
              "frequency": 433_920_000, "modulation": ["OOK", "ASK", "2-FSK", "GFSK"][code],
              "frameIntervalUs": 195000,
            ] as JSON
          var enc = doc["encoding"] as! JSON
          enc["type"] = kind
          enc["bitOrder"] = order
          if code > 0 { enc["periodNs"] = 0 }
          if code == 1 {
            enc["zero"] = [100, 120]
            enc["one"] = [100, 300]
          }
          if code >= 2 {
            enc["zero"] = [120, 120]
            enc["one"] = [120, 120]
          }
          doc["encoding"] = enc
          var fields = doc["frame"] as! [JSON]
          fields[2]["algorithm"] = ["CRC16", "SUM8", "CRC8", "XOR8"][code]
          doc["frame"] = fields
          let s = try Show.parse(json(doc))
          let colors = (0..<groups).map { [0xff0000, 0xff00, 0xff, 0][$0 % 4] }
          let h = try s.encode(colors)
          XCTAssertEqual(try s.decode(h), colors)
          XCTAssertThrowsError(try s.decode("00" + h.dropFirst(2)))
          var edges = [Int]()
          func edge(_ n: Int) {
            if let last = edges.last, (last > 0) == (n > 0) {
              edges[edges.count - 1] += n
            } else {
              edges.append(n)
            }
          }
          for bit in try binary(s.air(h).hex).prefix(s.size) {
            let p = s.pairs[Int(bit)]
            edge(code < 2 || bit == 1 ? p[0] : -p[0])
            edge(code == 2 && bit == 0 || code == 3 && bit == 1 ? p[1] : -p[1])
          }
          edge(286)
          edge(-890)
          let decoder = Pulses(s)
          var time = 0
          var found = ""
          for e in edges {
            if let m = decoder.edge(e, time) { found = m.hex }
            time += abs(e)
          }
          XCTAssertEqual(found, h, "\(format) \(kind) \(order)")
          tested += 1
        }
      }
    }
    XCTAssertEqual(tested, 56)
  }
  func testSensorRecording() throws {
    for k in [300000,348000,387000,464000,779000,928000] {
      XCTAssertEqual(try dial(String(Double(k)/1000), receive: true), k)
    }
    for k in [299999,348001,386999,464001,778999,928001] { XCTAssertFalse(receiveBand(k)) }
    XCTAssertThrowsError(try dial("915"))
    let base = try Show.parse(String(contentsOf: asset("dongguan", "json"), encoding: .utf8))
    let c = try Capture(base, 915000, 2, -95)
    defer { try? FileManager.default.removeItem(at: c.url) }
    // ThermoPro TX-7B, PCM, 108 us per bit, excluding the trailing low.
    let packet = try XCTUnwrap(Data(base64Encoded: "UAAAsGyAbABsgGwAbIBsAGyAbABsgGwAbIBsAGyAbABsgGwAbIBsAGyAbABsgGwAbIBsAGyAbABsgGwAbIBsAGyAbADYgGwAbIDYAGyA2ABsgGwAbIBsAGyAbABsgNgAbIBsANiAbABEgWwAbIBsAGyA2ABEgWwAbIB8BWyAbABsgNgAbIDYANiA9AJsgGwAsIFsAGyAbABsgGwAbIDYAGyAbABsgGwAbIBsANiAbABsgGwAbIBsAGyAbABsgBwCsIFsAGyA2ABsgGwA2IBsAGyA2ABsgGwA2IBsAGyA2ABsgGwA2IBsAGyA2ABsgGwA2IBsAGyA2ABsgA=="))
    _ = try c.push(Bytes(packet), clockTime)
    let live = try XCTUnwrap(c.idle(clockTime + 0.3))
    XCTAssertTrue(live.readings.first?.contains("ThermoPro-TX7B") == true)
    try c.file.close()
    let r = try Recording.load(c.url, base)
    XCTAssertEqual(r.khz, 915000)
    XCTAssertEqual(r.trace.readings, live.readings)
    XCTAssertEqual(try Recording.load(c.url, base, base).trace.readings, live.readings)
  }

  func testContinuousUnknownStream() throws {
    let base = try Show.parse(String(contentsOf: asset("dongguan", "json"), encoding: .utf8))
    let lock = try SignalLock([76,0,159,6,0,1,218,236,18])
    let c = try Capture(base, lock.khz, lock.profile, lock.gate, lock: lock, lightState: "on")
    defer { try? FileManager.default.removeItem(at: c.url) }
    // 25 fps, 20 s, 80 bits per frame with changing data and no gap.
    for seq in 0..<2000 {
      if seq == 1000 { try c.attenuation(c.origin + 10, 6, -67) }
      var block: Bytes = [80] + le(seq, 2) + [208]
      for j in 0..<20 {
        let k = 7 + 20 * seq + j
        let hi = ((k / 80) >> (k % 16)) & 1 == 1 ? 310 : 190
        block += le(32768 + hi, 2) + le(500 - hi, 2)
      }
      _ = try c.push(block, c.origin + Double(seq) / 100)
    }
    try c.file.close()
    let sample = try Recording.load(c.url, base)
    let rows = try String(contentsOf: c.url, encoding: .utf8).split(separator: "\n")
    XCTAssertEqual(try object(String(rows[0]))["attenuation_db"] as? Int, 18)
    XCTAssertEqual(try object(String(rows[1001]))["attenuation_db"] as? Int, 6)
    XCTAssertEqual(sample.trace.edges, 80000)
    XCTAssertEqual(sample.trace.frames, 0)
    XCTAssertEqual(sample.trace.gaps, 0)
  }

  func testGuide() throws {
    let show = try Show.parse(String(contentsOf: asset("dongguan", "json"), encoding: .utf8))
    let lock = try SignalLock([76,0,159,6,0,1,190,208,0])
    XCTAssertEqual(lock.khz, 433920)
    XCTAssertThrowsError(try SignalLock([76,0,159,6,0,9,190,208,0]))
    XCTAssertThrowsError(try SignalLock([76,0,159,6,0,0,190,208,0]))
    XCTAssertThrowsError(try SignalLock([76,0,159,6,0,1,190,208,7]))
    XCTAssertThrowsError(try SignalLock([76]))
    // Three identical valid frames suffice, even at a steady colour.
    let hex = try show.encode([0xff0000,0xff0000,0xff0000,0xff0000])
    var packet: Bytes = [80,0,0,180]
    for _ in 0..<3 {
      for bit in try binary(hex) {
        let pair = show.pairs[Int(bit)]
        packet += le(32768 + pair[0], 2) + le(pair[1], 2)
      }
      packet += le(32768 + 286, 2) + le(890, 2)
    }
    let c = try Capture(show, lock.khz, lock.profile, lock.gate, lock: lock, lightState: "on")
    defer { try? FileManager.default.removeItem(at: c.url) }
    _ = try c.push(packet, clockTime)
    try c.observe(clockTime, "color", "红")
    try c.observe(clockTime, "nearby", "相同")
    try c.file.close()
    let text = try String(contentsOf: c.url, encoding: .utf8)
    XCTAssertFalse(text.contains("protocol"))
    XCTAssertFalse(text.contains("MobileRF-frame"))
    let sample = try Recording.load(c.url, show)
    XCTAssertTrue(sample.rawOnly)
    XCTAssertEqual(sample.trace.edges, 486)
    XCTAssertEqual(sample.trace.frames, 0)
    XCTAssertEqual(sample.observations.count, 2)
    XCTAssertEqual(try Recording.load(c.url, show, show).marks.count, 3)
    let session = CaptureGuide(documents)
    XCTAssertFalse(session.expired(50))
    XCTAssertFalse(session.expired(69.99))
    XCTAssertTrue(session.expired(70))
    XCTAssertEqual(session.seconds, 0)
  }

  func testArchive() throws {
    let base = try Show.parse(String(contentsOf: asset("dongguan", "json"), encoding: .utf8))
    let h = try base.encode([0xff00, 0, 0, 0])
    var data: Bytes = [80, 0, 0, 160]
    for bit in try binary(h) {
      let pair = base.pairs[Int(bit)]
      data += le(32768 + pair[0], 2) + le(pair[1], 2)
    }
    data += le(32768 + 286, 2) + le(890, 2)
    let c = try Capture(base, 433920, 0, -92)
    let path = c.url
    defer { try? FileManager.default.removeItem(at: path) }
    _ = try c.push(data, clockTime)
    try c.observe(c.origin + 1.5, "light_off")
    try c.lost(8)
    try c.file.close()
    let rows = try String(contentsOf: path, encoding: .utf8).split(separator: "\n")
    let mark = try object(String(try XCTUnwrap(rows.first { $0.contains("light_off") })))
    XCTAssertEqual(mark["t_ms"] as? Int, 1500)
    let r = try Recording.load(path, base)
    XCTAssertEqual(r.marks.first?.hex, h)
    XCTAssertEqual(r.trace.loss, 8)
    XCTAssertEqual(r.lightOff, [1500])
    XCTAssertEqual(try Recording.load(path, base, base).marks.first?.hex, h)
  }
  func testStageAndStorage() throws {
    let s = try Show.parse(String(contentsOf: asset("dongguan", "json"), encoding: .utf8))
    var event = Event(s)
    event.stage.tracks = [
      Track(enabled: true, effect: .hold, paint: 0xff0000),
      Track(enabled: true, effect: .pulse, paint: 0xff00, bpm: 60),
      Track(enabled: true, effect: .music, paint: 0xff),
      Track(
        enabled: true, effect: .score, bpm: 120,
        score: [Cue(color: 0, beats: 1), Cue(color: 0xffffff, beats: 1)]),
    ]
    let restored = try JSONDecoder().decode(Event.self, from: JSONEncoder().encode(event))
    XCTAssertEqual(restored.stage.colors(0, 0), [0xff0000, 0xff00, 0, 0])
    XCTAssertEqual(restored.stage.colors(0.5, 1), [0xff0000, 0, 0xff, 0xffffff])
    XCTAssertThrowsError(try Firmware(data: Data(repeating: 0, count: 8192)))
    XCTAssertThrowsError(
      try Show.parse(s.raw.replacingOccurrences(of: "\"groups\": 4", with: "\"groups\": 50")))
  }
  func testOTA() throws {
    let image = try Firmware(asset("mobilerf", "bin"))
    XCTAssertEqual(versionCode(image.version), 601)
    var u = Upgrade(image: image)
    XCTAssertEqual(try u.next(182).count, 37)
    try u.ack([75, 79, 0] + le(65536))
    while u.offset < image.bytes.count {
      let packet = try u.next(182)
      XCTAssertEqual(packet.number(1), u.offset)
      XCTAssertLessThanOrEqual(packet.count, 182)
      XCTAssertEqual(u.offset / 65536, (u.until - 1) / 65536)
      try u.ack([75, 87, 0] + le(u.until))
    }
    XCTAssertEqual(try u.next(182), [70])
    try u.ack([75, 70, 0] + le(image.bytes.count))
    XCTAssertTrue(u.done)
  }
}

extension Compatibility {
  func testFirmwareFeed() throws {
    let image = try Firmware(asset("mobilerf", "bin"))
    let fields: JSON = [
      "model": "mobilerf-esp32c3", "version": image.version,
      "size": image.bytes.count, "gzipSize": 340072, "sha256": image.digest.hex.lowercased(),
    ]
    func parse(_ changes: JSON = [:]) throws -> FirmwareRelease {
      try FirmwareRelease.parse(
        JSONSerialization.data(withJSONObject: fields.merging(changes) { _, v in v }))
    }
    let item = try parse()
    XCTAssertTrue(item.newer(than: "0.4.2"))
    XCTAssertFalse(item.newer(than: image.version))
    XCTAssertFalse(item.newer(than: "0.10.0"))
    XCTAssertFalse(item.newer(than: ""))
    XCTAssertEqual(try item.verify(image).digest, image.digest)
    XCTAssertThrowsError(try parse(["model": "other"]))
    XCTAssertThrowsError(try parse(["version": "../test"]))
    XCTAssertThrowsError(try parse(["size": 0x200000]))
    XCTAssertThrowsError(try parse(["sha256": String(repeating: "0", count: 64)]).verify(image))
    XCTAssertThrowsError(try FirmwareRelease.parse(Data(repeating: 0, count: 8193)))
  }

  @MainActor func testConnectedFirmwareCheck() async throws {
    try XCTSkipUnless(ProcessInfo.processInfo.environment["MOBILERF_ONLINE"] == "1")
    let radio = Radio()
    let before = radio.automaticCheck
    defer {
      radio.disconnect()
      radio.automaticCheck = before
    }
    radio.automaticCheck = true
    radio.ready = true
    radio.reportVersion("0.4.1")
    XCTAssertTrue(radio.checking)
    for _ in 0..<200 where radio.checking { try await Task.sleep(for: .milliseconds(100)) }
    let published = try XCTUnwrap(radio.release).version
    XCTAssertNil(radio.upgrade)
    radio.reportVersion("0.4.1")
    XCTAssertFalse(radio.checking)
    radio.disconnect()
    XCTAssertNil(radio.release)
    radio.automaticCheck = false
    radio.ready = true
    radio.reportVersion(published)
    XCTAssertFalse(radio.checking)
    radio.checkFirmware()
    XCTAssertTrue(radio.checking)
    for _ in 0..<200 where radio.checking { try await Task.sleep(for: .milliseconds(100)) }
    XCTAssertNil(radio.release)
    XCTAssertTrue(radio.checkResult.contains("已是最新"))
    radio.checkFirmware()
    radio.disconnect()
    XCTAssertFalse(radio.checking)
    XCTAssertEqual(radio.checkResult, "")
  }

  func testLiveFirmwareFeed() async throws {
    try XCTSkipUnless(ProcessInfo.processInfo.environment["MOBILERF_ONLINE"] == "1")
    let item = try await FirmwareRelease.latest()
    let image = try await item.download()
    XCTAssertEqual(image.version, item.version)
    print("OTA live", image.version, image.bytes.count, image.digest.hex)
  }
}
