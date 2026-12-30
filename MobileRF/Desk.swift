import SwiftUI
import UniformTypeIdentifiers

extension Color {
  init(rgb: Int) {
    self.init(
      red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255,
      blue: Double(rgb & 255) / 255)
  }
  var rgb: Int {
    var r = CGFloat()
    var g = CGFloat()
    var b = CGFloat()
    var a = CGFloat()
    UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
    return Int((r * 255).rounded()) << 16 | Int((g * 255).rounded()) << 8 | Int((b * 255).rounded())
  }
}
extension Binding where Value == Int {
  var color: Binding<Color> {
    Binding<Color>(get: { Color(rgb: wrappedValue) }, set: { wrappedValue = $0.rgb })
  }
  var decimal: Binding<Double> {
    Binding<Double>(get: { Double(wrappedValue) }, set: { wrappedValue = Int($0.rounded()) })
  }
}
let mint = Color(rgb: 0x55e4bf)
@main struct MobileRFApp: App {
  @State private var radio = Radio()
  @Environment(\.scenePhase) var phase
  var body: some Scene {
    WindowGroup {
      Root(r: radio).preferredColorScheme(.dark).tint(mint)
        .onChange(of: phase) { _, phase in
          if phase == .background {
            radio.background()
          } else if phase == .inactive && radio.mode != 0 {
            radio.stop()
          }
        }
        .onChange(of: radio.busy) { _, busy in UIApplication.shared.isIdleTimerDisabled = busy }
    }
  }
}
struct Root: View {
  @Bindable var r: Radio
  @State var tab = 0
  @State var devices = false
  var body: some View {
    VStack(spacing: 0) {
      HStack {
        VStack(alignment: .leading, spacing: 4) {
          Label("MobileRF", systemImage: "waveform").font(.title2.bold())
          Text(r.status).font(.caption).foregroundStyle(r.busy ? mint : .secondary)
          if r.mode == 1 && !r.guided { Text("RSSI  \(r.dbm) dBm").font(.caption.monospacedDigit()) }
        }
        Spacer()
        if r.mode != 0 {
          Button("停止", systemImage: "stop.fill", action: r.stop).buttonStyle(.borderedProminent)
            .tint(.red).disabled(r.ending)
        } else {
          Button {
            devices = true
          } label: {
            Label(
              r.selected.map(r.label) ?? "选择设备", systemImage: "antenna.radiowaves.left.and.right"
            ).lineLimit(1)
          }.buttonStyle(.bordered)
        }
      }.padding(.horizontal).padding(.vertical, 10)
      if r.ready, !r.busy, let item = r.release {
        Button("发现新固件 " + item.version + " · 查看升级") { devices = true }
          .font(.subheadline).padding(.bottom, 6)
      }
      TabView(selection: Binding(get: { tab }, set: { if !r.busy { tab = $0 } })) {
        Receiver(r: r, connect: { devices = true }).tabItem { Label("接收", systemImage: "waveform.path.ecg") }.tag(0)
        Lights(r: r, book: r.book).id(r.book.event.raw).tabItem {
          Label("灯控", systemImage: "lightbulb.led.fill")
        }.tag(1)
        Player(r: r).tabItem { Label("档案", systemImage: "archivebox") }.tag(2)
        LibraryView(r: r, book: r.book, tab: $tab).tabItem {
          Label("协议库", systemImage: "books.vertical")
        }.tag(3)
      }
    }.sheet(isPresented: $devices) { Devices(r: r) }
      .onChange(of: tab) { _, page in if page != 1 { r.music.stop() } }
  }
}
struct Devices: View {
  @Bindable var r: Radio
  @Environment(\.dismiss) var dismiss
  @State var alias = ""
  @State var image: Firmware?
  @State var importing = false
  @State var confirm = false
  @State var link = UserDefaults.standard.string(forKey: "firmwareURL") ?? ""
  @State var loading = false
  @State var downloadTask: Task<Void, Never>?
  var boards: [Board] {
    r.boards.values.sorted { a, b in
      if a.id.uuidString == r.last { return a.id != b.id }
      if b.id.uuidString == r.last { return false }
      return a.signal > b.signal
    }
  }
  var body: some View {
    NavigationStack {
      Form {
        Section(r.status) {
          if let b = r.selected {
            LabeledContent(b.name, value: "\(b.signal) dBm")
            TextField("设备备注", text: $alias).onAppear { alias = r.aliases[b.id.uuidString] ?? "" }
            Button("保存备注") {
              let s = alias.trimmingCharacters(in: .whitespaces)
              r.aliases[b.id.uuidString] = s.isEmpty ? nil : s
            }
            Button("断开连接", role: .destructive) { r.disconnect() }.disabled(r.busy)
          } else {
            ForEach(boards) { b in
              Button {
                r.connect(b)
              } label: {
                LabeledContent(
                  r.label(b) + (b.id.uuidString == r.last ? " · 上次" : ""), value: "\(b.signal) dBm")
              }
            }
            Button(r.scanning ? "停止搜索" : "重新搜索") {
              if r.scanning { r.stopScan() } else { r.scan() }
            }
          }
        }
        if r.ready {
          Section("固件升级") {
            LabeledContent(
              "当前版本", value: r.version.isEmpty ? "不支持升级" : "\(r.version) · OTA \(r.slot)")
            if let u = r.upgrade {
              ProgressView(value: Double(u.offset), total: Double(u.image.bytes.count))
              Text(
                u.waiting == 70 ? "正在验签" : "\(u.offset / 1024) / \(u.image.bytes.count / 1024) KiB")
            } else {
              if versionCode(r.version) >= 0 {
                Toggle("连接时自动检查", isOn: $r.automaticCheck).disabled(r.checking || loading)
                if !r.checkResult.isEmpty { Text(r.checkResult).font(.footnote) }
                Button("检查固件更新") { r.checkFirmware() }.disabled(r.checking || loading)
                if let item = r.release {
                  Button("下载 \(item.version) · \((item.gzipSize + 1023) / 1024) KiB") {
                    download { try await item.download() }
                  }.disabled(loading)
                }
                if loading { ProgressView("正在下载并校验…") }
              }
              Button("使用内置固件") { load(asset("mobilerf", "bin")) }.disabled(loading)
              Button("选择 .bin 文件") { importing = true }.disabled(loading)
              DisclosureGroup("自定义直链") {
                TextField("HTTPS 固件直链", text: $link).keyboardType(.URL).autocorrectionDisabled()
                  .textInputAutocapitalization(.never)
                Button("下载并比较版本") {
                  let address = link.trimmingCharacters(in: .whitespacesAndNewlines)
                  download {
                    let firmware = try await Firmware.fetch(address)
                    if URL(string: address)?.query == nil {
                      UserDefaults.standard.set(address, forKey: "firmwareURL")
                    }
                    return firmware
                  }
                }.disabled(loading || link.isEmpty)
              }
              if let image {
                Text("v\(image.version) · \(image.bytes.count / 1024) KiB")
                Text(image.digest.hex).font(.caption2.monospaced()).textSelection(.enabled)
                if versionCode(image.version) <= versionCode(r.version) {
                  Text("当前固件已是此版本或更高版本").font(.footnote)
                }
                Button("开始升级") { confirm = true }.disabled(
                  r.version.isEmpty || versionCode(image.version) <= versionCode(r.version))
              }
            }
          }
        }
        if !r.message.isEmpty { Text(r.message) }
        Text(
          "首次配对请核对数字，在手机确认后短按 BOOT。固件 0.4.3 起可绑定 5 台手机，第 6 台会替换最早绑定的一台。切换前先断开当前手机。被替换的手机需先在系统中忽略设备再配对。无连接时长按 BOOT 8 秒会清除全部绑定。"
        )
        .font(.footnote).foregroundStyle(.secondary)
      }.navigationTitle("我的设备").toolbar { Button("完成") { dismiss() }.disabled(r.busy) }
    }.onAppear { if r.selected == nil { r.scan() } }.onDisappear {
      r.stopScan()
      resetDownload()
    }
    .onChange(of: r.ready) { _, ready in if ready && r.guided && r.guideReady { dismiss() } }
    .onChange(of: r.selected?.id) { _, _ in resetDownload() }
    .interactiveDismissDisabled(r.busy)
    .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
      do { try access(result) { load($0) } } catch { r.message = error.localizedDescription }
    }.alert("升级至 " + (image?.version ?? "") + " 后设备会重启，请保持前台和供电", isPresented: $confirm) {
      Button("取消", role: .cancel) {}
      Button("升级") { if let image { r.update(image) } }
    }
  }
  func resetDownload() {
    downloadTask?.cancel()
    downloadTask = nil
    loading = false
    image = nil
    confirm = false
  }
  func download(_ fetch: @escaping () async throws -> Firmware) {
    guard !loading, let board = r.selected?.id else { return }
    loading = true
    image = nil
    r.message = ""
    downloadTask = Task { @MainActor in
      defer { if !Task.isCancelled { loading = false } }
      do {
        let result = try await fetch()
        guard !Task.isCancelled, r.ready, r.selected?.id == board else { return }
        image = result
      } catch {
        if !Task.isCancelled { r.message = error.localizedDescription }
      }
    }
  }
  func load(_ url: URL) {
    do {
      image = try Firmware(url)
      r.message = ""
    } catch {
      image = nil
      r.message = error.localizedDescription
    }
  }
}
func access(_ result: Result<URL, Error>, _ action: (URL) throws -> Void) throws {
  let url = try result.get()
  let granted = url.startAccessingSecurityScopedResource()
  defer { if granted { url.stopAccessingSecurityScopedResource() } }
  try action(url)
}
struct Tune: View {
  var receive = false
  @Binding var value: String
  var body: some View {
    HStack {
      Menu("频率") {
        ForEach((receive ? ["315", "345", "868.3", "915"] : []) + ["433.92", "433.42", "434.04", "390", "418", "450"], id: \.self) { f in
          Button(f) { value = f }
        }
      }
      TextField("433.92", text: $value).multilineTextAlignment(.trailing).keyboardType(.decimalPad)
        .monospacedDigit()
      Text("MHz").foregroundStyle(.secondary)
    }
  }
}
struct Scope: View {
  let trace: Trace
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("脉冲波形").bold()
        Spacer()
        Text(trace.edges == 0 ? "等待信号" : "\(trace.signal) dBm").font(.caption.monospacedDigit())
          .foregroundStyle(mint)
      }
      Canvas { ctx, s in
        var grid = Path()
        for i in 0...12 {
          let x = s.width * CGFloat(i) / 12
          grid.move(to: .init(x: x, y: 0))
          grid.addLine(to: .init(x: x, y: s.height))
        }
        for i in 0...4 {
          let y = s.height * CGFloat(i) / 4
          grid.move(to: .init(x: 0, y: y))
          grid.addLine(to: .init(x: s.width, y: y))
        }
        ctx.stroke(grid, with: .color(.white.opacity(0.1)), lineWidth: 0.7)
        var path = Path()
        var x = CGFloat(0)
        let total = trace.wave.reduce(0) { $0 + abs($1) }
        if total == 0 {
          path.move(to: .init(x: 0, y: s.height / 2))
          path.addLine(to: .init(x: s.width, y: s.height / 2))
        }
        for v in trace.wave {
          let y = s.height * (v > 0 ? 0.18 : 0.82)
          let pt = CGPoint(x: x, y: y)
          if x == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
          x += s.width * CGFloat(abs(v)) / CGFloat(total)
          path.addLine(to: .init(x: x, y: y))
        }
        ctx.stroke(path, with: .color(mint), lineWidth: 1.6)
      }.frame(height: 110)
      HStack {
        metric("脉冲", trace.edges)
        metric("有效帧", trace.frames)
        metric("断点", trace.gaps)
        metric("溢出", trace.loss)
      }
      if !trace.hex.isEmpty { Text(trace.hex).font(.caption.monospaced()).textSelection(.enabled) }
      if !trace.wave.isEmpty {
        Text(trace.hint).font(.caption2.monospaced()).foregroundStyle(.secondary)
      }
    }.padding().background(Color(rgb: 0x0b232a), in: RoundedRectangle(cornerRadius: 18))
  }
  func metric(_ name: String, _ n: Int) -> some View {
    VStack {
      Text("\(n)").font(.headline.monospacedDigit())
      Text(name).font(.caption).foregroundStyle(.secondary)
    }.frame(maxWidth: .infinity)
  }
}
struct Readings: View {
  let trace: Trace
  var body: some View {
    Section("rtl_433 · 最近识别结果") {
      if trace.readings.isEmpty {
        Text("暂未识别到设备，请检查频率和解调方式。").foregroundStyle(.secondary)
      }
      ForEach(trace.readings, id: \.self) { text in
        Text(text).font(.subheadline).textSelection(.enabled)
      }
    }
  }
}
struct Receiver: View {
  @Bindable var r: Radio
  let connect: () -> Void
  var body: some View {
    VStack(spacing: 0) {
      if !r.busy {
        Picker("接收方式", selection: $r.guided) {
          Text("荧光棒向导").tag(true)
          Text("手动接收").tag(false)
        }.pickerStyle(.segmented).padding(.horizontal)
      }
      if r.guided { GuidedReceiver(r: r, connect: connect) }
      else { manual }
    }
  }
  private var manual: some View {
    Form {
      Scope(trace: r.trace).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
      if r.trace.edges > 0 { Readings(trace: r.trace) }
      Section(r.book.show.name) {
        Tune(receive: true, value: $r.frequency)
        Text("接收 300–348、387–464、779–928 MHz。扩展频段需固件 0.5.0，433 MHz 天线在其他频段可能收不到信号。")
          .font(.caption).foregroundStyle(.secondary)
        Picker("解调", selection: $r.profile) {
          ForEach(profiles.indices, id: \.self) { Text(profiles[$0]) }
        }
        VStack {
          LabeledContent("记录门限", value: "\(r.gate) dBm")
          Slider(value: $r.gate.decimal, in: -124 ... -40, step: 1)
        }
      }.disabled(r.busy)
      Section {
        Button {
          r.receive()
        } label: {
          Label("开始接收并录制", systemImage: "record.circle").frame(maxWidth: .infinity)
        }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!r.ready || r.busy)
      } footer: {
        Text("录制自动保存至「文件」中的 MobileRF 文件夹。切换应用会停止录制。")
      }
    }.scrollDismissesKeyboard(.immediately)
  }
}
struct Lamps: View {
  let colors: [Int]
  var body: some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: min(4, max(1, colors.count))))
    {
      ForEach(colors.indices, id: \.self) { i in
        VStack {
          Capsule().fill(Color(rgb: colors[i])).overlay(Capsule().stroke(.white.opacity(0.18)))
            .frame(width: 27, height: 74).shadow(
              color: Color(rgb: colors[i]).opacity(0.7), radius: 11)
          Text("\(i+1) 区").font(.caption)
        }
      }
    }.padding(.vertical, 12)
  }
}
struct Output: View {
  @Bindable var r: Radio
  let spec: Show
  @Binding var frequency: String
  var clip: Clip? = nil
  @State var action: String?
  var body: some View {
    Section {
      Tune(value: $frequency)
      Picker("发射功率", selection: $r.power) {
        ForEach(0..<r.available, id: \.self) { Text("\(powers[$0]) dBm") }
      }
      Button("开始发射") { action = "" }.disabled(!r.ready || clip?.frames.isEmpty == true)
      if clip == nil {
        ForEach((spec.commands ?? [:]).keys.sorted(), id: \.self) { key in
          Button("单帧 · " + key) { action = key }.disabled(!r.ready)
        }
      }
    } footer: {
      Text("仅在获准的屏蔽环境中测试自有设备。未选区发送黑色。")
    }
    .disabled(r.busy)
    .alert(
      "确认发射" + (action ?? ""),
      isPresented: Binding(get: { action != nil }, set: { if !$0 { action = nil } }),
      presenting: action
    ) { key in
      Button("取消", role: .cancel) {}
      Button("发射", role: .destructive) {
        r.transmit(spec, frequency, clip: clip, special: spec.commands?[key])
      }
    } message: { _ in
      Text("\(frequency) MHz · \(powers[r.power]) dBm · " + spec.name)
    }
  }
}
struct Lights: View {
  @Bindable var r: Radio
  @Bindable var book: Book
  @State var zone = 0
  var body: some View {
    Form {
      Section(book.show.name + " · " + book.show.format) {
        TimelineView(.periodic(from: .now, by: 0.05)) { _ in
          Lamps(colors: r.colors().map { (try? book.show.unpack(book.show.quantize($0))) ?? 0 })
        }
        HStack {
          Picker("编辑分区", selection: $zone) {
            ForEach(book.stage.tracks.indices, id: \.self) { Text("\($0+1) 区") }
          }
          Button("全部启用") {
            var stage = book.stage
            for i in stage.tracks.indices { stage.tracks[i].enabled = true }
            book.stage = stage
          }.buttonStyle(.borderless)
        }
      }
      if book.stage.tracks.indices.contains(zone) {
        let index = zone
        TrackEditor(
          track: Binding(
            get: {
              book.stage.tracks.indices.contains(index) ? book.stage.tracks[index] : Track()
            },
            set: { track in
              if book.stage.tracks.indices.contains(index) { book.stage.tracks[index] = track }
            }), zone: index
        ).id(index)
        Button("将本区设置应用到所有分区") {
          let t = book.stage.tracks[zone]
          book.stage.tracks = Array(repeating: t, count: book.show.groups)
        }
      }
      if book.stage.music {
        Section("环境节拍 · 不保存音频") {
          Button(r.music.active ? "关闭麦克风" : "开启麦克风") {
            if r.music.active { r.music.stop() } else { r.music.start(book) }
          }
          Stepper("灵敏度 \(book.stage.sensitivity)", value: $book.stage.sensitivity, in: 1...10)
          Stepper("衰减 \(book.stage.decay) ms", value: $book.stage.decay, in: 80...1000, step: 20)
          if !r.music.error.isEmpty { Text(r.music.error) }
        }
      }
      Output(r: r, spec: book.show, frequency: $r.frequency)
    }.onChange(of: book.stage.music) { _, enabled in if !enabled { r.music.stop() } }
      .scrollDismissesKeyboard(.immediately)
  }
}
struct TrackEditor: View {
  @Binding var track: Track
  let zone: Int
  var body: some View {
    Section {
      Toggle("启用第 \(zone+1) 区", isOn: $track.enabled)
      Picker("灯效", selection: $track.effect) {
        ForEach(Effect.allCases, id: \.self) { Text($0.rawValue) }
      }
      ColorPicker("颜色", selection: $track.paint.color, supportsOpacity: false)
      HStack {
        Text("亮度")
        Slider(value: $track.level.decimal, in: 0...15, step: 1)
        Text("\(track.level)")
      }
      Stepper("速度 \(track.bpm) BPM", value: $track.bpm, in: 20...300, step: 5)
      Toggle("反向", isOn: $track.reverse)
    }
    if track.effect == .score {
      Section("循环编排") {
        ForEach($track.score) { $cue in
          VStack {
            HStack {
              ColorPicker("颜色", selection: $cue.color.color, supportsOpacity: false)
              Toggle("渐变", isOn: $cue.fade)
            }
            Stepper("\(cue.beats) 拍", value: $cue.beats, in: 1...64)
          }
        }.onDelete { if $0.count < track.score.count { track.score.remove(atOffsets: $0) } }
          .onMove { track.score.move(fromOffsets: $0, toOffset: $1) }
        Button("添加片段") { track.score.append(Cue(color: track.paint)) }
      }
    }
  }
}
