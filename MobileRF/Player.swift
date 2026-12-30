import SwiftUI

extension Recording {
  func candidate(_ wave: [Int]) throws -> String {
    var doc = try object(spec.raw)
    var radio = doc["radio"] as! JSON
    var enc = doc["encoding"] as! JSON
    for key in ["city", "artist", "year", "commands"] { doc[key] = nil }
    doc["name"] = "待验证 · \(khz) kHz"
    doc["template"] = "脉冲候选"
    radio["frequency"] = khz * 1000
    if let i = profiles.firstIndex(of: profile) {
      radio["modulation"] = ["OOK", "OOK", "2-FSK", "GFSK"][i]
      radio["rate"] = i == 1 ? 38400 : 9600
    }
    var pairs = [[Int]]()
    for (a, b) in zip(wave, wave.dropFirst())
    where (20...2000).contains(a) && (20...2000).contains(-b) { pairs.append([a, -b]) }
    if pairs.count >= 10 {
      let l = pairs.count / 5
      let h = pairs.count * 4 / 5
      let diffs = [0, 1].map { i in
        let v = pairs.map { $0[i] }.sorted()
        return v[h] - v[l]
      }
      let ppm = diffs[1] * 2 > diffs[0] * 3
      let i = ppm ? 1 : 0
      pairs.sort { $0[i] < $1[i] }
      if max(diffs[0], diffs[1]) >= 10 {
        enc["type"] = ppm ? "PPM" : "PWM"
        enc["periodNs"] = 0
        enc["zero"] = pairs[l]
        enc["one"] = pairs[h]
        let needed =
          spec.size * max(pairs[l].reduce(0, +), pairs[h].reduce(0, +)) + spec.pairs[2].reduce(0, +)
        radio["frameIntervalUs"] = max(needed, spec.interval)
      }
    }
    doc["radio"] = radio
    doc["encoding"] = enc
    return try json(doc, pretty: true)
  }
}
struct Player: View {
  let r: Radio
  @State var files = [URL]()
  @State var url: URL?
  @State var recording: Recording?
  @State var importing = false
  @State var loading = false
  @State var error = ""
  @State var draft: Draft?
  @State var start = "0"
  @State var length = "10"
  @State var loop = true
  @State var slow = false
  @State var playing: Double?
  @State var tune = ""
  @State var window = 0
  @State var clip = Clip(frames: [], interval: 1, loop: true)
  var body: some View {
    Form {
      if loading { ProgressView("读取档案…") }
      if !error.isEmpty { Text(error).foregroundStyle(.orange) }
      if let rec = recording {
        Section {
          Button("返回档案") {
            recording = nil
            playing = nil
            error = ""
          }.disabled(r.busy || loading)
          Text("\(rec.rawOnly ? "未知协议" : rec.spec.name) · \(rec.khz) kHz · \(rec.profile) · \(rec.marks.count) 帧")
          if let url { ShareLink(item: url) { Text("分享 JSONL") } }
        }
        if !rec.lightOff.isEmpty {
          let times = rec.lightOff.prefix(12).map { "\(Double($0)/1000) 秒" }
          Text("手动标记熄灯 · " + times.joined(separator: "、") + (rec.lightOff.count > 12 ? "…" : ""))
        }
        if !rec.observations.isEmpty {
          Text("现场标记\n" + rec.observations.prefix(20).joined(separator: "\n"))
        }
        if rec.trace.edges > 0 && !rec.rawOnly { Readings(trace: rec.trace) }
        else if rec.marks.isEmpty && rec.trace.edges == 0 { Text("这段录制没有收到信号。") }
        if !rec.marks.isEmpty {
          preview(rec)
          Output(r: r, spec: rec.spec, frequency: $tune, clip: clip).disabled(loading)
        }
        if rec.windows.indices.contains(window) {
          let snapshot = rec.windows[window]
          Section("脉冲快照 · \(snapshot.0) ms · 溢出 \(rec.trace.loss)") {
            Scope(trace: snapshot.1)
            if rec.windows.count > 1 {
              Slider(value: $window.decimal, in: 0...Double(rec.windows.count - 1), step: 1)
            }
            Button("从快照生成协议草稿") {
              do { draft = Draft(raw: try rec.candidate(snapshot.1.wave)) } catch {
                self.error = error.localizedDescription
              }
            }
            Button("按当前场次重新解码") { if let url { open(url, r.book.show) } }
          }.disabled(r.busy || loading)
        }
      } else {
        Section {
          Button("打开 JSONL", systemImage: "folder") { importing = true }
          Button("试灯样例 · 红绿渐变 10 秒", systemImage: "play.circle") {
            open(asset("redgreen", "jsonl"))
          }
        }.disabled(loading || r.busy)
        Section("本机录制") {
          if files.isEmpty { Text("暂无录制").foregroundStyle(.secondary) }
          ForEach(files, id: \.self) { f in
            Button(f.lastPathComponent) { open(f) }.disabled(loading || r.busy)
          }
        }
      }
    }.onAppear { refresh() }.onChange(of: r.revision) { _, _ in refresh() }
      .onDisappear { playing = nil }.onChange(of: r.busy) { _, busy in if busy { playing = nil } }
      .onChange(of: [start, length, String(loop)]) { _, _ in cut() }
      .sheet(item: $draft) { Editor(r: r, text: $0.raw) }
      .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
        do {
          try access(result) { file in
            let dest = documents.appendingPathComponent("Import-" + UUID().uuidString + ".jsonl")
            try FileManager.default.copyItem(at: file, to: dest)
            refresh()
            open(dest)
          }
        } catch { self.error = error.localizedDescription }
      }.scrollDismissesKeyboard(.immediately)
  }
  func preview(_ rec: Recording) -> some View {
    Section {
      TimelineView(.periodic(from: .now, by: 0.04)) { _ in
        let elapsed = playing.map { (clockTime - $0) * (slow ? 0.25 : 1) } ?? 0
        let h = r.mode == 2 ? r.hex : clip.frame(elapsed)
        VStack {
          Lamps(colors: (try? rec.spec.decode(h ?? "")) ?? [])
          Text(h ?? "片段结束或无有效帧").font(.caption.monospaced())
        }.onChange(of: h) { _, v in if v == nil { playing = nil } }
      }
      HStack {
        Text("起点 (秒)")
        TextField("0", text: $start)
        Text("时长 (秒)")
        TextField("10", text: $length)
      }.keyboardType(.decimalPad)
      Toggle("循环", isOn: $loop)
      Toggle("预览慢放 ×0.25", isOn: $slow).onChange(of: slow) { _, _ in playing = nil }
      Button(playing == nil ? "离线预览 · \(clip.frames.count) 帧" : "停止预览") {
        playing = playing == nil ? clockTime : nil
      }.disabled(clip.frames.isEmpty)
    }.disabled(r.busy)
  }
  func refresh() {
    files =
      ((try? FileManager.default.contentsOfDirectory(at: documents, includingPropertiesForKeys: nil))
      ?? []).filter { $0.pathExtension == "jsonl" }.sorted {
        $0.lastPathComponent > $1.lastPathComponent
      }
  }
  func cut() {
    playing = nil
    clip.frames = []
    guard let rec = recording, let a = Double(start), let n = Double(length),
      (0...604800).contains(a), (0.001...3600).contains(n)
    else { return }
    let first = Int(a * 1e6)
    let end = first + Int(n * 1e6)
    let chosen = rec.marks.filter { $0.us >= first && $0.us < end }
    guard let base = chosen.first?.us else { return }
    clip = Clip(
      frames: chosen.map { Mark(us: $0.us - base, hex: $0.hex) }, interval: rec.spec.interval,
      loop: loop)
  }
  func open(_ source: URL, _ spec: Show? = nil) {
    let base = r.book.base
    loading = true
    playing = nil
    error = ""
    Task {
      defer { loading = false }
      do {
        let rec = try await Task.detached { try Recording.load(source, base, spec) }.value
        url = source
        window = 0
        recording = rec
        tune = String(Double(rec.khz) / 1000)
        let firstLit = rec.marks.first { m in
          (try? rec.spec.decode(m.hex).contains { $0 != 0 }) == true
        }
        start = String(Double(firstLit?.us ?? rec.marks.first?.us ?? 0) / 1e6)
        length = "10"
        cut()
      } catch { self.error = error.localizedDescription }
    }
  }
}
