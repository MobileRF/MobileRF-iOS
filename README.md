# MobileRF iOS

[项目主页](https://github.com/MobileRF/MobileRF) · [硬件](https://github.com/MobileRF/MobileRF-Hardware) · [固件源码](https://github.com/MobileRF/MobileRF-Firmware) · [Android](https://github.com/MobileRF/MobileRF-Android) · [iOS](https://github.com/MobileRF/MobileRF-iOS)

SwiftUI 原生应用，支持 iOS / iPadOS 17 及以上。使用 CoreBluetooth 与 MobileRF BLE v3 固件通信。工程已内置 rtl_433 解码源码。打开 [MobileRF.xcodeproj](MobileRF.xcodeproj)，选择 MobileRF scheme。真机运行时在 Signing & Capabilities 选择开发团队。工程预设 Bundle ID 为 `org.mobilerf.ios`，没有写入个人签名信息。

## 荧光棒向导

向导用于未知协议的连续灯控信号。接收器需固件 0.6.1 或更新版本。连接后点「亮着，开始搜索」。荧光棒常亮同一种颜色也可以。请保持前台，天线不要遮挡。

接收器每隔 100 kHz 扫描三个频段，候选峰最低 −92 dBm。从最强频点开始，依次尝试 OOK 38.4、2-FSK、GFSK。OOK 9.6 仅留给手动接收。锁定门限按当前频点的扫描强度减 18 dB、最低 −92 dBm 设定。满足门限且解调出高低电平就连续录制 20 秒，不检查帧长、内容、重复或帧间间隔。无线干扰也可能被录入。

自动录制期间，接收器每 100 ms 根据估计输入峰值调节 0、6、12、18 dB 衰减。锁定后不按信号强度或脉宽丢弃原始脉冲。手动接收仍使用手动门限。硬件时间分辨率、计时上限和 BLE 吞吐限制仍然存在。

向导的 JSONL 头使用 gate_scope=acquisition 表示 gate_dbm 仅用于锁定。attenuation_db 为初始衰减，后续 MobileRF-gain 行记录档位变化、新衰减、切换前测得的 before_dbm 和手机收到通知的 t_ms。

录制时可点选实际颜色、周围是否同色或熄灯。原始 JSONL 头标记 capture=unknown_lightstick，记录频点、解调配置、门限、扫描强度及 light_state，不附带场次协议。MobileRF-observation 的 event 为 color、nearby 或 light_off，t_ms 是从录制开始到点击的毫秒数。打开档案可查看标记；仅在手动重新解码时应用所选场次。

## 通用设备识别

手动接收页选择中心频率和一种解调配置，开始录制后自动尝试匹配 [rtl_433 脉冲解码器](Decoder/README.md)。结果显示最近 20 条不同读数。型号是协议匹配结果，可能对应多个品牌，部分协议缺少校验。请根据设备和重复读数确认。通用结果不会生成可发射的灯控帧。

打开含原始脉冲的手动录制档案，或选择其他灯控模板重新解码，都会按录制时的 OOK 或 FSK 配置重新识别。仅有灯控帧的文件无法还原脉冲。原始档案保持不变。

固件 0.5.0 起接收支持 300–348、387–464、779–928 MHz，步进 1 kHz。旧固件可通过 App 内置镜像手动升级。433 MHz 天线及匹配网络在其他频段可能明显失敏，甚至无法接收。发射和灯控模板仍为 387–464 MHz。

## 构建与测试

在 ios 目录执行以下命令。测试目的地可替换为本机已安装的模拟器。

```sh
xcodebuild test -project MobileRF.xcodeproj -scheme MobileRF -destination 'platform=iOS Simulator,name=iPhone 17' -parallel-testing-enabled NO
xcodebuild build -project MobileRF.xcodeproj -scheme MobileRF -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO
```

第二条命令仅验证真机目标编译。发布包需要单独完成签名、归档和分发。

- 工程使用 [Shared](Shared) 中的 dongguan.json、redgreen.jsonl 和 mobilerf.bin，单独克隆即可构建。更新 Android 资源后在 ios 目录执行 `./sync-assets.sh`，也可传入资源目录的绝对路径。升级固件时同步检查两端版本、测试中的版本断言和功率表。
- [协议说明](PROTOCOL.md) 和 [OTA 说明](OTA.md) 两端共用。协议 JSON 与录制 JSONL 可通过文件传递。场次、模板、编排、收藏与设备备注仅保存在本机，两个平台之间不会自动同步。
- 「协议库」导入配置后先检查，再保存启用。内置场次仅允许复制。「档案」可以打开旧 PWM81、MobileRF-v1 和 v2 文件。重新解码使用当前场次，保留原档案。候选协议需要人工核对。
- 默认仅启用第一区。灯控预览按协议颜色量化。音乐灯效需要手动开启麦克风，使用环境声音检测节拍，不保存录音。离开灯控页或进入后台会关闭麦克风。
- 「选择设备」按服务 UUID 搜索。设备备注关联 iOS 分配的外设标识。首次连接时写入受保护的查询命令以触发系统配对，核对数字后确认并短按 BOOT。固件 0.4.3 起最多记住 5 台手机，同时只连接 1 台。先断开当前手机再切换。第 6 台绑定时自动移除最早绑定的手机，普通重连不改变顺序。被移除的手机再次绑定前，请先在系统蓝牙设置中忽略该设备。无连接时长按 BOOT 8 秒会清除所有绑定。
- OTA 可读内置固件、本地签名 .bin 或 HTTPS 直链。手机检查镜像头、版本和传输摘要，板端完成签名验证。升级需保持前台和供电。断开后重新连接同一设备，核对版本或选择同一镜像续传。

## 实机验收

模拟器可运行样例和自动测试。以下项目需使用 iPhone 和实际板卡。

1. 检查配对、重新连接、备注、设备切换和旧版固件的功率限制。
2. 验证接收门限、波形、录制和跨平台重新读取，确认高负载下的断点与溢出记录。
3. 仅在获准的屏蔽环境内测试自有设备，先使用最低功率。检查分区灯效、麦克风节拍、回放、单帧命令，以及按停止、切入后台、短按 BOOT 和断连后的停发状态。
4. 使用测试板检查 OTA 传输、断点续传和重启后的版本及分区。

## 许可

代码依照 [GPL-2.0-or-later](LICENSE) 发布。灯控功能源自 [PlutoDroid](https://github.com/RightFS/PlutoDroid)。

随 App 提供的 mobilerf.bin 来自 MobileRF-Firmware 0.6.1（481f2de）。开发自己的分支时，请使用自己的签名密钥和更新地址。
