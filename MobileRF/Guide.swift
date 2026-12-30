import SwiftUI

struct GuideTune: Equatable {
  let khz: Int
  let profile: Int
  init(_ k: Int, _ p: Int) { khz = k; profile = p }

  static func plan(_ show: Show) -> [GuideTune] {
    let first = GuideTune(show.khz, show.profile)
    let options = [GuideTune(433920, 0), GuideTune(433920, 1), GuideTune(433420, 0),
                   GuideTune(434040, 0), GuideTune(433920, 2), GuideTune(433920, 3)]
    return [first] + options.filter { $0 != first }
  }
}

extension Trace {
  var hasLights: Bool { frames >= 3 }
}

@Observable final class CaptureGuide {
  let attempt: Int
  let url: URL
  private var start: Double?
  var seconds = 20
  var marks = 0
  var result: Trace?
  var failed = false
  var answer = ""
  init(_ attempt: Int, _ url: URL) {
    self.attempt = attempt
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
  private var colors: [Int]? {
    guard g != nil else { return [0x75ebc4,0x8cbcff,0xc39afa,0xff9abb,0xffcf84] }
    return sample.hasLights ? try? r.book.show.decode(sample.hex) : nil
  }
  private var title: String {
    guard let g else {
      if r.waitLights { return "亮起来就可以录" }
      if !r.guideReady { return "你的荧光棒亮着吗？" }
      return r.ready ? "准备好录 20 秒了吗？" : "连接你的 MobileRF 接收器"
    }
    if g.failed { return "录制没有完整保存" }
    if live {
      if !r.busy || r.ending { return "正在保存…" }
      return r.mode == 1 ? "正在采集 · 还剩 \(g.seconds) 秒" : "正在等待接收器响应…"
    }
    if sample.hasLights {
      if g.answer.isEmpty { return "有和荧光棒相近的颜色吗？" }
      return g.answer == "yes" ? "颜色对上了，录制已保存" : "已保存录制，颜色还没确认"
    }
    return sample.edges > 0 ? "收到了信号，还不能确认是灯控" : "这次没收到信号"
  }
  private var detail: String {
    guard let g else {
      if !r.guideReady { return "只要现场控制的荧光棒亮着就能录，一直亮同一种颜色也可以。" }
      if !r.ready { return "给接收器通电，打开手机蓝牙，选择自己的设备。首次配对请核对数字并短按接收器上的 BOOT 键。" }
      return "把接收器拿在手里，别遮住天线。保持这个页面打开，到时自动保存。全程只接收。"
    }
    if g.failed { return "请检查剩余空间和连接状态，再试一次。" }
    if live {
      return sample.hasLights ? "上方是各区灯光。看看哪一种颜色和你的荧光棒最接近。保持常亮也能继续采集。" :
        "保持这个页面打开，等倒计时结束即可。如果荧光棒熄灭了，可以点下方按钮标记。"
    }
    if sample.hasLights { return "上方是最后收到的分区颜色。不确定也可以分享这段录制，留给开发者分析。" }
    return sample.edges > 0 ? "已保留原始录制，可以分享给开发者分析。下一次会换一种接收设置。" :
      "检查接收器的天线。荧光棒还亮着就可以马上再试。"
  }
  private func choice(_ label: String, primary: Bool = false, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(label).font(.headline).foregroundStyle(primary ? Color.black : mint)
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(primary ? mint : mint.opacity(0.1), in: Capsule())
    }
  }
  @ViewBuilder private var actions: some View {
    if let g {
      if live {
        if r.mode == 1 && !r.ending {
          choice("荧光棒刚熄灭了") { r.markLightOff() }
          choice("提前结束并保存") { r.stop() }
        }
      } else if sample.hasLights && !g.failed && g.answer.isEmpty {
        choice("有，颜色对得上", primary: true) { g.answer = "yes" }
        choice("没有，颜色不一样") { g.answer = "no" }
        choice("没看清，先保留") { g.answer = "unsure" }
      } else {
        if g.result != nil && sample.edges > 0 {
          ShareLink(item: g.url) {
            Label("分享这段录制", systemImage: "square.and.arrow.up")
              .font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity, minHeight: 52)
              .background(mint, in: Capsule())
          }
        }
        if r.ready {
          let next = g.failed || g.answer == "yes" ? g.attempt : (g.attempt + 1) % GuideTune.plan(r.book.show).count
          choice(next == g.attempt ? "再录 20 秒" : "换一种方式再录 20 秒",
                 primary: g.result == nil || sample.edges == 0) { r.receive(attempt: next) }
        } else {
          choice("重新连接接收器", primary: true, action: connect)
        }
        choice("完成") { r.guide = nil; r.guideReady = false }
      }
    } else if !r.guideReady {
      choice(r.waitLights ? "现在亮了" : "亮着，开始准备", primary: true) {
        r.waitLights = false
        r.guideReady = true
      }
      if !r.waitLights { choice("还没亮") { r.waitLights = true } }
      choice("不确定，先试试") { r.waitLights = false; r.guideReady = true }
    } else {
      if r.ready { choice("开始采集 20 秒", primary: true) { r.receive(attempt: 0) } }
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
          if let colors {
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
              Text(sample.hasLights ? "已识别灯光数据" : sample.edges > 0 ? "发现无线信号，正在辨认" : "正在等待信号")
            }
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
