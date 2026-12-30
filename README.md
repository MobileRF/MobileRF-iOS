# MobileRF iOS

[项目主页](https://github.com/MobileRF/MobileRF) · [硬件](https://github.com/MobileRF/MobileRF-Hardware) · [固件源码](https://github.com/MobileRF/MobileRF-Firmware) · [Android](https://github.com/MobileRF/MobileRF-Android) · [iOS](https://github.com/MobileRF/MobileRF-iOS)

SwiftUI 原生应用，支持 iOS / iPadOS 17 及以上。使用 CoreBluetooth 与 MobileRF BLE v3 固件通信。工程没有第三方依赖。打开 [MobileRF.xcodeproj](MobileRF.xcodeproj)，选择 MobileRF scheme。真机运行时在 Signing & Capabilities 选择开发团队。工程预设 Bundle ID 为 `org.mobilerf.ios`，没有写入个人签名信息。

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

随 App 提供的 mobilerf.bin 来自 [MobileRF-Firmware v0.4.3](https://github.com/MobileRF/MobileRF-Firmware/tree/v0.4.3)。开发自己的分支时，请使用自己的签名密钥和更新地址。
