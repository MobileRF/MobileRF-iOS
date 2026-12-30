import AVFoundation
import CoreBluetooth
import Observation
import UIKit

struct Clip {
  var frames: [Mark]
  var interval: Int
  var loop: Bool
  func frame(_ elapsed: Double) -> String? {
    guard let last = frames.last else { return nil }
    let time = Int(max(0, elapsed) * 1_000_000)
    let duration = last.us + interval
    if time >= duration && !loop { return nil }
    let pos = time % duration
    var lo = 0
    var hi = frames.count
    while lo + 1 < hi {
      let mid = (lo + hi) / 2
      if frames[mid].us <= pos { lo = mid } else { hi = mid }
    }
    return frames[lo].hex
  }
}
func receiveBand(_ khz: Int) -> Bool {
  (300000...348000).contains(khz) || (387000...464000).contains(khz)
    || (779000...928000).contains(khz)
}
func dial(_ value: String, receive: Bool = false) throws -> Int {
  guard let d = Double(value.replacingOccurrences(of: ",", with: ".")), (300...928).contains(d),
    abs(d * 1000 - (d * 1000).rounded()) < 0.000001
  else { throw Failure("请输入有效频率，步进 0.001 MHz") }
  let khz = Int((d * 1000).rounded())
  try check(receive ? receiveBand(khz) : (387000...464000).contains(khz),
            receive ? "接收范围 300–348、387–464、779–928 MHz" : "发射范围 387–464 MHz")
  return khz
}
@Observable final class Music {
  private var engine: AVAudioEngine?
  var active = false
  var error = ""
  var hit = -10.0
  private var baseline = 0.0
  func start(_ book: Book) {
    AVAudioApplication.requestRecordPermission { [weak self] ok in
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        guard ok else {
          self.error = "请在系统设置中允许麦克风"
          return
        }
        guard !self.active && book.stage.music && UIApplication.shared.applicationState == .active
        else { return }
        do {
          let session = AVAudioSession.sharedInstance()
          try session.setCategory(.playAndRecord, options: [.mixWithOthers, .defaultToSpeaker])
          try session.setActive(true)
          let audio = AVAudioEngine()
          let input = audio.inputNode
          self.engine = audio
          let format = input.outputFormat(forBus: 0)
          try check(format.channelCount > 0 && format.sampleRate > 0, "麦克风不可用")
          input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            var bass = 0.0
            var sum = 0.0
            for i in 0..<Int(buffer.frameLength) {
              let x = Double(samples[i])
              bass += 0.032 * (x - bass)
              sum += bass * bass + 0.04 * x * x
            }
            let e = sqrt(sum / Double(buffer.frameLength))
            DispatchQueue.main.async {
              guard let self, self.active else { return }
              if clockTime - self.hit >= 0.2
                && e > max(0.0005, self.baseline * (1.9 - Double(book.stage.sensitivity) * 0.085))
              {
                self.hit = clockTime
              }
              self.baseline += 0.08 * (e - self.baseline)
            }
          }
          try audio.start()
          self.active = true
          self.error = ""
        } catch {
          self.stop()
          self.error = error.localizedDescription
        }
      }
    }
  }
  func stop() {
    guard let engine else { return }
    engine.stop()
    engine.inputNode.removeTap(onBus: 0)
    self.engine = nil
    active = false
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }
}
struct Board: Identifiable {
  let device: CBPeripheral, name: String
  var signal: Int
  var id: UUID { device.identifier }
}
@Observable final class Radio: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
  let book = Book(), music = Music()
  let service = CBUUID(string: "0f13a000-5eee-483c-bf29-73436b9ac29d"),
    control = CBUUID(string: "0f13a001-5eee-483c-bf29-73436b9ac29d")
  private var central: CBCentralManager?
  private var peer: CBPeripheral?
  private var channel: CBCharacteristic?
  var boards = [UUID: Board]()
  var scanning = false
  var ready = false
  var status = "未连接"
  var version = ""
  var automaticCheck = UserDefaults.standard.object(forKey: "automaticCheck") as? Bool ?? true {
    didSet {
      UserDefaults.standard.set(automaticCheck, forKey: "automaticCheck")
      if automaticCheck { checkFirmware() }
    }
  }
  private(set) var release: FirmwareRelease?
  private(set) var checkResult = ""
  private(set) var checking = false
  private var checkTask: Task<Void, Never>?
  private func resetCheck() {
    checkTask?.cancel()
    checkTask = nil
    checking = false
    release = nil
    checkResult = ""
  }
  // The same version is reported every second while connected.
  func reportVersion(_ reported: String) {
    guard reported != version else { return }
    resetCheck()
    version = reported
    if automaticCheck { checkFirmware() }
  }
  func checkFirmware() {
    guard ready, !checking, upgrade == nil, versionCode(version) >= 0 else { return }
    let running = version
    checking = true
    release = nil
    checkResult = "正在检查固件…"
    checkTask = Task { @MainActor [weak self] in
      do {
        let item = try await FirmwareRelease.latest()
        guard !Task.isCancelled, let self, self.ready, self.version == running else { return }
        self.checking = false
        if item.newer(than: running) {
          self.release = item
          self.checkResult = "发现新固件 " + item.version
        } else {
          self.checkResult = "已是最新版本（线上 " + item.version + "）"
        }
      } catch {
        guard !Task.isCancelled, let self else { return }
        self.checking = false
        self.checkResult = "检查失败，请检查网络后重试"
      }
    }
  }
  var slot = 0
  var aliases = UserDefaults.standard.dictionary(forKey: "aliases") as? [String: String] ?? [:] {
    didSet { UserDefaults.standard.set(aliases, forKey: "aliases") }
  }
  var last = UserDefaults.standard.string(forKey: "last")
  var selected: Board? { peer.flatMap { boards[$0.identifier] } }
  func label(_ b: Board) -> String { aliases[b.id.uuidString] ?? b.name }
  var busy: Bool { mode != 0 || upgrade != nil }
  var mode = 0
  var ending = false
  var dbm = -127
  var loss = 0
  var profile = 0
  var guided = true
  var searching = false
  var searchError = ""
  var lightState = "unsure"
  var scanSupported: Bool { versionCode(version) >= 601 }
  var guideReady = false
  var waitLights = false
  var guide: CaptureGuide?
  var gate = -92
  var frequency = ""
  var power = 0
  var trace = Trace()
  var revision = 0
  var hex = ""
  var message = ""
  var upgrade: Upgrade?
  var available: Int { versionCode(version) >= 402 ? 8 : 3 }
  private var expected: (UUID, String)?
  private var scanUntil = 0.0
  private var seen = 0.0
  private var sent = 0.0
  private var requested = 0.0
  private var lastSignal = 0.0
  private var started = 0.0
  private var pending = false
  private var stopSent = false
  private var proto = 0
  private var counter = 0
  private var command = false
  private var capture: Capture?
  private var sending: Show?
  private var clip: Clip?
  private let worker = DispatchQueue(label: "org.mobilerf.capture")
  private var backlog = 0
  let origin = clockTime
  override init() {
    super.init()
    sync()
    let timer = Timer(timeInterval: 0.02, repeats: true) { [weak self] _ in self?.tick() }
    RunLoop.main.add(timer, forMode: .common)
  }
  func sync() {
    guide = nil
    guideReady = false
    waitLights = false
    frequency = String(Double(book.show.khz) / 1000)
    profile = book.show.profile
    trace = Trace()
    music.stop()
  }
  func scan() {
    guard peer == nil else { return }
    scanning = true
    boards = [:]
    scanUntil = clockTime + 18
    status = "搜索设备…"
    if central == nil {
      central = CBCentralManager(delegate: self, queue: nil)
    } else if let central {
      centralManagerDidUpdateState(central)
    }
  }
  func stopScan() {
    if scanning {
      central?.stopScan()
      scanning = false
      status = boards.isEmpty ? "未发现设备" : "请选择设备"
    }
  }
  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    if central.state == .poweredOn {
      if scanning {
        central.scanForPeripherals(
          withServices: [service], options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
      }
    } else if central.state != .unknown {
      disconnect(central.state == .unauthorized ? "请允许蓝牙权限" : "蓝牙不可用")
    }
  }
  func centralManager(
    _ central: CBCentralManager, didDiscover p: CBPeripheral, advertisementData a: [String: Any],
    rssi RSSI: NSNumber
  ) {
    guard scanning else { return }
    boards[p.identifier] = Board(
      device: p, name: a[CBAdvertisementDataLocalNameKey] as? String ?? p.name ?? "MobileRF",
      signal: RSSI.intValue)
  }
  func connect(_ b: Board) {
    guard peer == nil else { return }
    stopScan()
    peer = b.device
    peer?.delegate = self
    requested = clockTime
    status = "确认配对后短按 BOOT"
    central?.connect(b.device)
  }
  func disconnect(_ reason: String = "已断开") {
    stopScan()
    if let peer {
      peer.delegate = nil
      central?.cancelPeripheralConnection(peer)
    }
    if upgrade != nil { message = "传输中断，重连后核对版本或选择同一固件续传" }
    upgrade = nil
    peer = nil
    channel = nil
    ready = false
    pending = false
    power = 0
    resetCheck()
    version = ""
    proto = 0
    finish(reason)
  }
  func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
    if peer === p { p.discoverServices([service]) }
  }
  func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?)
  { if peer === p { disconnect("连接失败") } }
  func centralManager(
    _ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?
  ) { if peer === p { disconnect() } }
  func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
    guard peer === p else { return }
    guard let s = p.services?.first(where: { $0.uuid == service }) else {
      return disconnect("未发现服务")
    }
    p.discoverCharacteristics([control], for: s)
  }
  func peripheral(
    _ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?
  ) {
    guard peer === p else { return }
    guard let c = service.characteristics?.first(where: { $0.uuid == control }) else {
      return disconnect("未发现控制特征")
    }
    channel = c
    p.setNotifyValue(true, for: c)
  }
  func peripheral(
    _ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?
  ) {
    guard peer === p else { return }
    guard c.isNotifying else { return disconnect("订阅失败") }
    write([63])
  }
  func peripheral(_ p: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
    if p === peer && error == nil { boards[p.identifier]?.signal = RSSI.intValue }
  }
  private var limit: Int { min(244, peer?.maximumWriteValueLength(for: .withoutResponse) ?? 0) }
  private func write(_ b: Bytes) {
    guard let peer, let channel, !pending, b.count <= limit else {
      return disconnect("蓝牙写入长度或状态异常")
    }
    pending = true
    sent = clockTime
    peer.writeValue(Data(b), for: channel, type: .withResponse)
  }
  func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
    guard peer === p else { return }
    pending = false
    if let error { return disconnect(error.localizedDescription) }
    pump()
  }
  // The board ACK can arrive before CoreBluetooth completes its write. Wait for both.
  private func pump() {
    guard !pending else { return }
    if ending && !stopSent {
      stopSent = true
      write([88])
      return
    }
    if upgrade?.waiting == 0 {
      do { if let packet = try upgrade?.next(limit) { write(packet) } } catch {
        disconnect(error.localizedDescription)
      }
    }
  }
  func update(_ image: Firmware) {
    guard
      ready && !busy && !pending && versionCode(version) >= 0
        && versionCode(image.version) > versionCode(version) && limit >= 37
    else {
      message = "请检查版本和蓝牙连接"
      return
    }
    message = "升级中，请保持前台并保持供电"
    upgrade = Upgrade(image: image)
    status = "固件升级"
    pump()
  }
  func stop() {
    guard mode != 0 && !ending else { return }
    ending = true
    requested = clockTime
    status = "正在停止"
    pump()
  }
  func background() {
    stopScan()
    music.stop()
    if upgrade != nil {
      disconnect("升级暂停")
    } else if mode != 0 {
      stop()
      disconnect("已切入后台，已断开")
    }
  }
  private func finish(_ reason: String) {
    searching = false
    if let c = capture {
      capture = nil
      let session = guide
      worker.async {
        do {
          c.reader.sensors()
          try c.file.close()
          DispatchQueue.main.async {
            if self.capture == nil { self.trace = c.reader.trace }
            if c.writeFailed { session?.failed = true }
            else { session?.result = c.reader.trace }
            self.revision += 1
          }
        } catch { DispatchQueue.main.async { session?.failed = true; self.status = error.localizedDescription } }
      }
    }
    mode = 0
    ending = false
    stopSent = false
    clip = nil
    sending = nil
    status = reason
  }
  private func begin(_ data: Bytes) {
    requested = clockTime
    mode = -1
    status = "等待设备响应"
    write(data)
  }
  func observe(_ event: String, _ value: String = "") {
    guard let capture, let guide, mode == 1, !ending else { return }
    switch event {
    case "color": guide.color = value
    case "nearby": guide.nearby = value
    case "light_off": guide.marks += 1; guide.color = ""
    default: return
    }
    let now = clockTime
    store(capture) {
      try capture.observe(now, event, value)
      return nil
    }
  }
  func search() {
    guard ready && !busy && !pending && scanSupported else { return }
    guideReady = true
    guide = nil
    searchError = ""
    searching = true
    begin([65,1])
  }
  private func locked(_ b: Bytes) {
    guard searching && !ending else { return }
    do {
      let lock = try SignalLock(b)
      let c = try Capture(book.show, lock.khz, lock.profile, lock.gate, lock: lock, lightState: lightState)
      capture = c
      guide = CaptureGuide(c.url)
      trace = Trace()
      searching = false
      mode = 1
      status = "正在录制"
    } catch {
      searchError = "无法开始录制，请检查存储空间"
      stop()
    }
  }
  func receive() {
    guard ready && !busy && !pending else { return }
    do {
      let f = try dial(frequency, receive: true)
      try check((387000...464000).contains(f) || versionCode(version) >= 500,
                "请先升级至随 App 提供的固件 0.5.0 或更新版本")
      capture = try Capture(book.show, f, profile, gate)
      guide = nil
      trace = Trace()
      begin([82] + le(f) + [UInt8(profile), UInt8(truncatingIfNeeded: gate)])
    } catch { status = error.localizedDescription }
  }
  func colors() -> [Int] {
    let stage = book.stage
    let pulse = music.active ? max(0, 1 - (clockTime - music.hit) * 1000 / Double(stage.decay)) : 0
    return stage.colors(clockTime - origin, pulse)
  }
  func transmit(_ spec: Show, _ tune: String, clip: Clip? = nil, special: String? = nil) {
    guard ready && !busy && !pending else { return }
    do {
      try check(proto == 3 && power < available, "请升级设备固件")
      if clip == nil && special == nil { try check(!book.stage.music || music.active, "请先开启麦克风") }
      let h = try special ?? clip?.frames.first?.hex ?? spec.encode(colors())
      let data = try spec.start(dial(tune), power, h, command: special != nil)
      try check(data.count <= limit, "蓝牙 MTU 太小")
      sending = spec
      self.clip = clip
      command = special != nil
      hex = h
      counter = 0
      begin(data)
    } catch { status = error.localizedDescription }
  }
  private func store(_ c: Capture, _ action: @escaping () throws -> Trace?) {
    if backlog > 800 {
      stop()
      return
    }
    backlog += 1
    worker.async {
      let result = Result { try action() }
      if case .failure = result { c.writeFailed = true }
      DispatchQueue.main.async {
        self.backlog -= 1
        guard c === self.capture else { return }
        do { if let trace = try result.get() { self.trace = trace } } catch {
          self.disconnect("保存失败 " + error.localizedDescription)
        }
      }
    }
  }
  func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
    guard p === peer, let data = c.value, error == nil else { return }
    let b = Bytes(data)
    let now = clockTime
    if b.first == 74, b.count == 3, guide != nil, let capture, [0,6,12,18].contains(b[1]) {
      store(capture) {
        try capture.attenuation(now, Int(b[1]), Int(Int8(bitPattern: b[2])))
        return nil
      }
      return
    }
    if b.first == 76 { locked(b); return }
    if b.first == 75, upgrade != nil {
      do {
        try upgrade?.ack(b)
        if let u = upgrade, u.done {
          expected = (p.identifier, u.image.version)
          message = "验签通过，设备重启后请重连"
          upgrade = nil
          disconnect("等待重启")
        } else {
          pump()
        }
      } catch {
        message = error.localizedDescription
        upgrade = nil
        disconnect("升级失败")
      }
      return
    }
    if b.first == 68 || b.first == 80, let capture {
      store(capture) { try capture.push(b, now) }
      return
    }
    guard b.first == 83 && b.count >= 9 else { return }
    seen = now
    if !ready {
      ready = true
      last = p.identifier.uuidString
      UserDefaults.standard.set(last, forKey: "last")
      status = "已连接 · 待机"
    }
    if b.count >= 20 && b[9] == 1 {
      slot = Int(b[10])
      reportVersion(field(b[11..<20]))
      if let (id, target) = expected, id == p.identifier {
        message = target == version ? "升级成功 · " + version : "未切换到 " + target
        expected = nil
      }
    }
    proto = Int(b[4])
    dbm = Int(Int8(bitPattern: b[2]))
    loss = b.number(5)
    if let capture {
      let n = loss
      store(capture) {
        try capture.lost(n)
        return capture.idle(now)
      }
    }
    guard mode != 0 else { return }
    if b[1] == 0 {
      if mode == -1 && !ending && b[3] == 0 && now - requested < 1.2 { return }
      if searching && !ending {
        searchError = b[3] == 8 ? "没有收到足够强且能读出数据的信号" : "搜索已中止"
      }
      finish(b[3] == 8 ? "未读到数据" : b[3] == 0 ? "已连接 · 待机" : "设备错误 \(b[3]) · 已停止")
    } else if !ending {
      if searching && b[1] == 1 { searchError = "未收到频点信息，请重新搜索"; stop(); return }
      if b[1] == 2 && mode != 2 { started = now }
      mode = Int(b[1])
      status = mode == 3 ? "正在扫频" : mode == 4 ? "正在尝试解调" : mode == 1 ? "接收中" : "发射中"
    }
  }
  // Start the replay clock only after the board reports TX mode.
  private func tick() {
    let now = clockTime
    if scanning && now > scanUntil { stopScan() }
    guard let peer else { return }
    guard ready else {
      if now - requested > 45 { disconnect("配对超时") }
      return
    }
    if upgrade != nil {
      if now - sent > 12 { disconnect("升级超时") }
      return
    }
    if now - seen > 4.5 || pending && now - sent > 3.5
      || (ending || mode == -1) && now - requested > 3.5
    {
      disconnect("设备响应超时")
      return
    }
    if !busy && !pending && now - lastSignal > 2 {
      peer.readRSSI()
      lastSignal = now
    }
    if mode == 1 && !ending && capture != nil && guide?.expired(now) == true { stop() }
    guard !ending && !pending && mode == 2 && !command, let spec = sending else { return }
    do {
      let next: String
      if let clip {
        guard let h = clip.frame(now - started) else { return stop() }
        next = h
      } else {
        if book.stage.music && !music.active { return stop() }
        next = try spec.encode(colors())
      }
      if next != hex || now - sent > 0.4 {
        hex = next
        counter += 1
        let h =
          try clip == nil && spec.frame.contains(where: { $0.type == "sequence" })
          ? spec.encode(spec.decode(next), counter) : next
        write([85] + (try spec.air(h)))
      }
    } catch { stop() }
  }
}
