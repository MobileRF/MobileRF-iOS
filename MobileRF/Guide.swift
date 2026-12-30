import SwiftUI

let colorChoices = ["红","橙","黄","绿","蓝","紫","粉","白","其他"]
let neighborChoices = ["相同","不同","看不清"]

struct SignalLock {
  let khz: Int, profile: Int, gate: Int, dbm: Int, attenuation: Int
  init(_ packet: Bytes) throws {
    try check(packet.count == 9 && packet[0] == 76)
    khz = packet.number(1)
    profile = Int(packet[5])
    gate = Int(Int8(bitPattern: packet[6]))
    dbm = Int(Int8(bitPattern: packet[7]))
    attenuation = Int(packet[8])
    try check(receiveBand(khz) && (1...3).contains(profile) && [0,6,12,18].contains(attenuation)
              && (-92 ... -18).contains(gate) && (-92 ... 0).contains(dbm))
  }
}

@Observable final class CaptureGuide {
  let url: URL
  private var start: Double?
  var seconds = 20
  var marks = 0
  var result: Trace?
  var failed = false
  var color = ""
  var nearby = ""
  init(_ url: URL) {
    self.url = url
  }
  func expired(_ now: Double) -> Bool {
    let first = start ?? now
    if start == nil { start = first }
    let left = max(0, 20 - Int(now - first))
    if left != seconds { seconds = left }
    return left == 0
  }
}

struct GuidedReceiver: View {
  let r: Radio
  let connect: () -> Void
  private var g: CaptureGuide? { r.guide }
  private var sample: Trace { g?.result ?? r.trace }
  private var live: Bool { g != nil && g?.result == nil && g?.failed == false }
  private var step: Int { g != nil ? (live ? 3 : 4) : (r.guideReady ? 2 : 1) }
  private let colors = [0x75ebc4,0x8cbcff,0xc39afa,0xff9abb,0xffcf84]
  private func prepare(_ state: String) {
    r.lightState = state
    r.waitLights = false
    r.guideReady = true
    if r.ready && r.scanSupported { r.search() }
  }
  private var title: String {
    if r.searching { return r.mode == 4 ? "正在尝试不同接收方式" : "正在搜索现场信号" }
    guard let g else {
      if r.waitLights { return "亮起来就可以录" }
      if !r.guideReady { return "你的荧光棒亮着吗？" }
      if !r.ready { return "连接你的 MobileRF 接收器" }
      if !r.scanSupported { return "请先更新接收器" }
      return r.searchError.isEmpty ? "准备好搜索信号了吗？" : r.searchError
    }
    if g.failed { return "录制没有完整保存" }
    if live {
      if !r.busy || r.ending { return "正在保存…" }
      return r.mode == 1 ? "正在采集 · 还剩 \(g.seconds) 秒" : "正在等待接收器响应…"
    }
    return sample.edges > 0 ? "原始信号已保存" : "这次没收到信号"
  }
  private var detail: String {
    if r.searching { return "从最强的频点开始尝试接收。读到数据后会自动录制 20 秒，请保持页面打开。" }
    guard let g else {
      if !r.guideReady { return "只要现场控制的荧光棒亮着就能录，一直亮同一种颜色也可以。" }
      if !r.ready { return "给接收器通电，打开手机蓝牙，选择自己的设备。首次配对请核对数字并短按接收器上的 BOOT 键。" }
      if !r.scanSupported { return "自动搜索需要固件 0.6.1 或更新版本。请在我的设备里选择使用内置固件。" }
      return "请让天线保持无遮挡。收到数据后会自动录制 20 秒。"
    }
    if g.failed { return "请检查剩余空间和连接状态，再试一次。" }
    if live { return "可以点选你看到的颜色，颜色变了可以再点。一直亮着也能录，不回答也会保存。" }
    return sample.edges > 0 ? "录制可能包含其他无线信号。可以分享给开发者，也可以重新搜索。" :
      "检查接收器的天线。荧光棒还亮着就可以马上再试。"
  }
  private func choice(_ label: String, primary: Bool = false, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(label).font(.headline).foregroundStyle(primary ? Color.black : mint)
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(primary ? mint : mint.opacity(0.1), in: Capsule())
    }
  }
  private func options(_ labels: [String], _ event: String, _ selection: String) -> some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3)) {
      ForEach(labels, id: \.self) { value in
        Button { r.observe(event, value) } label: {
          Text(value).frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(selection == value ? Color.black : mint)
            .background(selection == value ? mint : mint.opacity(0.1), in: Capsule())
        }
      }
    }
  }
  @ViewBuilder private var actions: some View {
    if r.searching {
      ProgressView()
      choice("取消搜索") { r.stop() }
    } else if let g {
      if live {
        if r.mode == 1 && !r.ending {
          Text("你手里的荧光棒是什么颜色？").bold()
          options(colorChoices, "color", g.color)
          Text("旁边人的荧光棒和你颜色一样吗？").bold()
          options(neighborChoices, "nearby", g.nearby)
          choice("荧光棒刚熄灭了") { r.observe("light_off") }
          choice("提前结束并保存") { r.stop() }
        }
      } else {
        if g.result != nil && sample.edges > 0 {
          ShareLink(item: g.url) {
            Label("分享这段录制", systemImage: "square.and.arrow.up")
              .font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity, minHeight: 52)
              .background(mint, in: Capsule())
          }
        }
        if r.ready {
          choice("重新搜索并录制", primary: g.result == nil || sample.edges == 0) { r.search() }
        } else {
          choice("重新连接接收器", primary: true, action: connect)
        }
        choice("完成") { r.guide = nil; r.guideReady = false }
      }
    } else if !r.guideReady {
      choice(r.waitLights ? "现在亮了" : r.ready && r.scanSupported ? "亮着，开始搜索" : "亮着，继续", primary: true) {
        prepare("on")
      }
      if !r.waitLights { choice("还没亮") { r.waitLights = true } }
      choice("不确定，先试试") { prepare("unsure") }
    } else {
      if r.ready && r.scanSupported { choice("自动搜索并录制", primary: true) { r.search() } }
      else if r.ready { choice("打开固件升级", primary: true, action: connect) }
      else { choice("选择接收器", primary: true, action: connect) }
      choice("返回上一步") { r.guideReady = false }
    }
  }
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        HStack {
          Text("荧光棒采集").font(.title2.bold())
          Spacer()
          Text("\(step) / 4").foregroundStyle(mint)
        }
        ProgressView(value: Double(step)/4)
        VStack(alignment: .leading, spacing: 14) {
          if g == nil && !r.searching {
            HStack(spacing: 12) {
              ForEach(0..<min(8,colors.count), id: \.self) { i in
                Capsule().fill(Color(rgb: colors[i]))
                  .frame(width: 18, height: g == nil ? CGFloat(72 - 12 * abs(i-2)) : 64)
              }
            }.frame(maxWidth: .infinity, minHeight: 76)
          }
          Text(title).font(.title2.bold())
          Text(detail).foregroundStyle(.secondary)
          if let g {
            if live {
              ProgressView(value: 1 - Double(g.seconds)/20)
              Text(sample.edges > 0 ? "正在记录无线信号" : "正在等待信号")
            }
            if !g.color.isEmpty { Text("现场标记 · " + g.color) }
            if !g.nearby.isEmpty { Text("周围 · " + g.nearby) }
            if g.marks > 0 { Text("已标记 \(g.marks) 次熄灯") }
            if g.result != nil {
              if g.seconds > 0 || sample.loss > 0 { Text("录制提前结束或数据有缺失，建议再录一次。").foregroundStyle(.orange) }
              Text("已存入「档案」\n" + g.url.lastPathComponent).font(.caption)
            }
          }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
          .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 22))
        actions
      }.padding()
    }
  }
}
