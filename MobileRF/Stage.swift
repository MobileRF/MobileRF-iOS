import Foundation
import Observation

var clockTime: Double { ProcessInfo.processInfo.systemUptime }
enum Effect: String, Codable, CaseIterable {
  case hold = "常亮"
  case pulse = "节拍"
  case breathe = "呼吸"
  case chase = "流水"
  case wave = "波浪"
  case pairs = "单双区"
  case rainbow = "彩虹"
  case music = "音乐"
  case score = "编排"
}
struct Cue: Codable, Identifiable {
  var id = UUID()
  var color: Int, beats = 2, fade = true
}
struct Track: Codable {
  var enabled = false, effect = Effect.breathe, paint = 0x3388ff, level = 15, bpm = 100,
    reverse = false
  var score = [Cue(color: 0x3388ff), Cue(color: 0xff2277)]
}
func blend(_ a: Int, _ b: Int, _ f: Double) -> Int {
  var value = 0
  for s in [16, 8, 0] {
    let x = (a >> s) & 255
    let y = (b >> s) & 255
    value |= Int((Double(x) + Double(y - x) * f).rounded()) << s
  }
  return value
}
struct Stage: Codable {
  var tracks: [Track], sensitivity = 5, decay = 320
  var music: Bool { tracks.contains { $0.enabled && $0.effect == .music } }
  func colors(_ seconds: Double, _ pulse: Double) -> [Int] {
    let rainbow = [0xff0000, 0xff7700, 0xffff00, 0x00ff00, 0xffff, 0xff, 0xaa00ff, 0xff0077]
    return tracks.indices.map { i in
      let a = tracks[i]
      guard a.enabled else { return 0 }
      let zones = tracks.indices.filter { tracks[$0].enabled && tracks[$0].effect == a.effect }
      let k = zones.firstIndex(of: i)!
      let z = a.reverse ? zones.count - 1 - k : k
      let t = max(0, seconds) * Double(a.bpm) / 60
      var c = a.paint
      switch a.effect {
      case .hold: break
      case .pulse: if t.truncatingRemainder(dividingBy: 1) >= 0.45 { c = 0 }
      case .breathe: c = blend(0, c, (1 + cos(.pi * t / 2)) / 2)
      case .music: c = blend(0, c, pulse)
      case .wave:
        c = blend(0, c, (1 + cos(2 * .pi * (t / 4 - Double(z) / Double(zones.count)))) / 2)
      case .pairs: if Int(t) % 2 != i % 2 { c = 0 }
      case .chase: if Int(t) % zones.count != z { c = 0 }
      case .rainbow:
        let p = (Int(t) + z) % 8
        c = blend(rainbow[p], rainbow[(p + 1) % 8], t - floor(t))
      case .score:
        var pos = t.truncatingRemainder(dividingBy: Double(a.score.reduce(0) { $0 + $1.beats }))
        for (index, q) in a.score.enumerated() {
          if pos < Double(q.beats) {
            c =
              q.fade
              ? blend(q.color, a.score[(index + 1) % a.score.count].color, pos / Double(q.beats))
              : q.color
            break
          }
          pos -= Double(q.beats)
        }
      }
      return blend(0, c, Double(a.level) / 15)
    }
  }
}
struct Stick: Codable, Identifiable {
  var id = UUID()
  var name: String, zone: Int
}
struct Event: Codable, Identifiable {
  var id = UUID()
  var raw: String, stage: Stage, sticks = [Stick]()
  init(_ s: Show) {
    raw = s.raw
    stage = Stage(
      tracks: (0..<s.groups).map { Track(enabled: $0 == 0, level: s.lighting.brightness ?? 15) })
  }
}
struct Library: Codable {
  var events: [Event], templates: [String]
  var active = 0
}
func asset(_ name: String, _ ext: String) -> URL {
  Bundle.main.url(forResource: name, withExtension: ext)!
}
@Observable final class Book {
  let base: Show
  var show: Show
  var library: Library { didSet { persist() } }
  var event: Event {
    get { library.events[library.active] }
    set { library.events[library.active] = newValue }
  }
  var stage: Stage {
    get { event.stage }
    set { event.stage = newValue }
  }
  private let file = URL.applicationSupportDirectory.appendingPathComponent("library.json")
  var error = ""
  init() {
    let initial = try! Show.parse(String(contentsOf: asset("dongguan", "json"), encoding: .utf8))
    base = initial
    if let data = try? Data(contentsOf: file),
      let l = try? JSONDecoder().decode(Library.self, from: data),
      l.events.indices.contains(l.active), let s = try? Show.parse(l.events[l.active].raw)
    {
      library = l
      show = s
    } else {
      library = Library(events: [Event(initial)], templates: [initial.raw])
      show = initial
    }
  }
  func persist() {
    do {
      try FileManager.default.createDirectory(
        at: .applicationSupportDirectory, withIntermediateDirectories: true)
      try JSONEncoder().encode(library).write(to: file, options: .atomic)
    } catch { self.error = error.localizedDescription }
  }
  func use(_ index: Int) throws {
    show = try Show.parse(library.events[index].raw)
    library.active = index
  }
  func save(_ s: Show, replace: Bool) throws {
    var next = Event(s)
    if replace {
      try check(
        library.active != 0 && event.sticks.allSatisfy { $0.zone < s.groups }, "请先移除超出新区数的收藏")
      next.id = event.id
      next.sticks = event.sticks
      next.stage = stage
      next.stage.tracks = Array((stage.tracks + next.stage.tracks).prefix(s.groups))
      event = next
    } else {
      library.events.append(next)
    }
    try use(replace ? library.active : library.events.count - 1)
  }
}
