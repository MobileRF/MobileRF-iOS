import SwiftUI

struct Draft: Identifiable {
  let id = UUID()
  let raw: String
}
struct LibraryView: View {
  @Bindable var r: Radio
  @Bindable var book: Book
  @Binding var tab: Int
  @State var draft: Draft?
  @State var importing = false
  @State var label = ""
  @State var zone = 0
  var body: some View {
    Form {
      Section("场次") {
        ForEach(Array(book.library.events.enumerated()), id: \.element.id) { index, event in
          if let s = try? Show.parse(event.raw) {
            Button {
              do {
                try book.use(index)
                r.sync()
                zone = 0
              } catch { book.error = error.localizedDescription }
            } label: {
              HStack {
                VStack(alignment: .leading) {
                  Text(s.name).foregroundStyle(.primary)
                  Text("\(s.encoding.type) · \(s.format) · \(s.groups) 区 · \(s.size) bit").font(
                    .caption
                  ).foregroundStyle(.secondary)
                }
                Spacer()
                if index == book.library.active { Image(systemName: "checkmark.circle.fill") }
              }
            }.swipeActions {
              if index > 0 && index != book.library.active && event.sticks.isEmpty {
                Button("删除", role: .destructive) {
                  var l = book.library
                  l.events.remove(at: index)
                  if index < l.active { l.active -= 1 }
                  book.library = l
                }
              }
            }
          }
        }
        Button("编辑或复制当前场次") { draft = Draft(raw: book.show.raw) }
        Menu("从模板新建") {
          ForEach(book.library.templates, id: \.self) { raw in
            if let s = try? Show.parse(raw) {
              Button(s.template ?? s.name) { draft = Draft(raw: raw) }
            }
          }
        }
        Button("导入 JSON") { importing = true }
        ShareLink(item: book.show.raw) { Text("分享 JSON 文本") }
        Button("导出至 MobileRF 文件夹") {
          do {
            let url = documents.appendingPathComponent("Show-" + book.event.id.uuidString + ".json")
            try book.show.raw.write(to: url, atomically: true, encoding: .utf8)
            book.error = "已导出 " + url.lastPathComponent
          } catch { book.error = error.localizedDescription }
        }
        if !book.error.isEmpty { Text(book.error).font(.footnote) }
      }
      Section("我的棒子 · " + book.show.name) {
        TextField("名称", text: $label)
        Picker("所属分区", selection: $zone) {
          ForEach(0..<book.show.groups, id: \.self) { Text("\($0+1) 区") }
        }
        Button("登记") {
          book.event.sticks.append(Stick(name: label, zone: zone))
          label = ""
        }.disabled(label.trimmingCharacters(in: .whitespaces).isEmpty)
        ForEach(book.event.sticks) { s in
          Button("\(s.name) · \(s.zone+1) 区") { preview([s.zone]) }
        }.onDelete { book.event.sticks.remove(atOffsets: $0) }
        Button("预览已收藏分区") { preview(book.event.sticks.map(\.zone)) }.disabled(
          book.event.sticks.isEmpty)
        Menu("单区预览") {
          ForEach(0..<book.show.groups, id: \.self) { i in Button("\(i+1) 区") { preview([i]) } }
        }
      }
    }.disabled(r.busy).sheet(item: $draft) { Editor(r: r, text: $0.raw) }
      .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .plainText]) { result in
        do {
          try access(result) { draft = Draft(raw: try String(contentsOf: $0, encoding: .utf8)) }
        } catch { book.error = error.localizedDescription }
      }.onChange(of: book.show.groups) { _, _ in zone = 0 }
  }
  func preview(_ zones: [Int]) {
    var stage = book.stage
    for i in stage.tracks.indices { stage.tracks[i].enabled = zones.contains(i) }
    book.stage = stage
    tab = 1
  }
}
struct Editor: View {
  let r: Radio
  @State var text: String
  @State var advanced = false
  @State var message = ""
  @Environment(\.dismiss) var dismiss
  func field(_ key: String, _ group: String? = nil, _ numeric: Bool = false) -> Binding<String> {
    Binding(
      get: {
        guard let root = try? object(text) else { return "" }
        let section = group.flatMap { root[$0] as? JSON } ?? root
        return section[key].map { String(describing: $0) } ?? ""
      },
      set: { value in
        do {
          var root = try object(text)
          var section = group.flatMap { root[$0] as? JSON } ?? root
          if numeric, let n = Int(value) { section[key] = n } else { section[key] = value }
          if let group { root[group] = section } else { root = section }
          text = try json(root, pretty: true)
        } catch { message = error.localizedDescription }
      })
  }
  var body: some View {
    NavigationStack {
      Form {
        Picker("编辑模式", selection: $advanced) {
          Text("常规").tag(false)
          Text("JSON").tag(true)
        }.pickerStyle(.segmented)
        if advanced {
          TextEditor(text: $text).font(.caption.monospaced()).frame(minHeight: 380)
            .autocorrectionDisabled().textInputAutocapitalization(.never)
        } else {
          Section("场次") {
            TextField("名称", text: field("name"))
            TextField("模板", text: field("template"))
            TextField("艺人", text: field("artist"))
            TextField("城市", text: field("city"))
            TextField("年份", text: field("year", nil, true))
          }
          Section("射频") {
            LabeledContent("频率 Hz") {
              TextField("Hz", text: field("frequency", "radio", true)).multilineTextAlignment(
                .trailing)
            }
            Picker("调制", selection: field("modulation", "radio")) {
              ForEach(["OOK", "ASK", "2-FSK", "GFSK"], id: \.self) { Text($0) }
            }
            Picker("速率", selection: field("rate", "radio", true)) {
              Text("9600").tag("9600")
              Text("38400").tag("38400")
            }
            LabeledContent("帧间隔 μs") {
              TextField("μs", text: field("frameIntervalUs", "radio", true)).multilineTextAlignment(
                .trailing)
            }
            LabeledContent("重复次数") {
              TextField("0 持续", text: field("repeat", "radio", true)).multilineTextAlignment(
                .trailing)
            }
          }
          Section("编码与灯光") {
            Picker("编码", selection: field("type", "encoding")) {
              ForEach(codecs, id: \.self) { Text($0) }
            }
            Picker("位序", selection: field("bitOrder", "encoding")) {
              Text("MSB").tag("MSB")
              Text("LSB").tag("LSB")
            }
            Picker("颜色", selection: field("colorFormat", "lighting")) {
              ForEach(formats, id: \.self) { Text($0) }
            }
            Picker("分区", selection: field("groups", "lighting", true)) {
              ForEach(1...16, id: \.self) { Text("\($0)").tag(String($0)) }
            }
            Picker("亮度", selection: field("brightness", "lighting", true)) {
              ForEach(0...15, id: \.self) { Text("\($0)").tag(String($0)) }
            }
            Text("时序、帧字段、调色板和特殊指令请在 JSON 中修改。").font(.caption)
          }
        }
        if !message.isEmpty { Text(message).foregroundStyle(.orange) }
        Button("新建并启用") { save(false) }
        if r.book.library.active > 0 {
          Button("覆盖当前场次 · " + r.book.show.name, role: .destructive) { save(true) }
        }
        Button("另存为模板") {
          do {
            let s = try Show.parse(text)
            for raw in r.book.library.templates {
              let other = try Show.parse(raw)
              try check((s.template ?? s.name) != (other.template ?? other.name), "模板名已存在")
            }
            r.book.library.templates.append(text)
            dismiss()
          } catch { message = error.localizedDescription }
        }
      }.navigationTitle("协议编辑").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("取消") { dismiss() } }
        .onAppear { advanced = (try? object(text)) == nil }
    }
  }
  func save(_ replace: Bool) {
    do {
      try r.book.save(Show.parse(text), replace: replace)
      r.sync()
      dismiss()
    } catch { message = error.localizedDescription }
  }
}
