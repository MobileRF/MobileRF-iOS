# MobileRF 蓝牙固件升级

从 App 0.4.4 起，连接支持 OTA 的设备并读到固件版本后，默认通过 HTTPS 查询一次[官方版本清单](https://www.tuneecu.vip/mobilerf/ota/latest.json)。查询不携带设备地址、备注或版本信息，版本号在手机本地比较。可在「我的设备 → 固件升级」关闭自动检查，或随时手动点「检查固件更新」。网络不可用时仍可正常使用设备。

仅发现更高版本时显示可选更新。点击「下载」后，手机通过 HTTPS 获取 gzip 压缩的签名固件，解压后检查型号、版本、镜像长度和 SHA-256。下载完成仍需手动确认升级。BLE 传输使用原始签名镜像，板端完成验签。内置固件、本地 .bin 和自定义 HTTPS 直链仍可使用。直链需直接返回 HTTP 200 和签名应用镜像，不支持跳转、ZIP 或合并烧录文件。不要在直链中放访问令牌。

确认板号和目标版本，保持供电，点击「升级 / 续传」。切换版本会重启蓝牙，关闭弹窗后重新连接同一设备，核对版本与分区。中途断开时可重新选择同一镜像续传，最多重传最近一个 64 KiB 块。升级时不能同时使用 CC1101，App 不会在后台自动发起升级。

## 维护

- 初次迁移需用 USB 烧入引导程序、分区表、初始 OTA 数据和签名应用。NVS 保持在 0x9000，大小 0x6000。不要擦除全片。以后更新只分发应用 .bin，日常升级不要再用完整 flash 命令重置 OTA 选择器。
- 在 firmware 目录使用 ESP-IDF 6.0.1，目标 esp32c3。签名私钥为本机 firmware/secure_boot_signing_key.pem，已忽略提交。请保管离线加密备份，不可上传、放进 APK 或随发布包分发。更换密钥后原板不会接受新签名，需要重新 USB 初始化。独立的新部署先用 espsecure generate-signing-key --version 2 secure_boot_signing_key.pem 创建自己的密钥。
- 修改 firmware/version.txt 为更高的 x.y.z 版本，每段最多两位。运行 idf.py build，使用 espsecure verify-signature --version 2 --keyfile secure_boot_signing_key.pem build/mobilerf.bin 验证，再分发 build/mobilerf.bin。如需随 Android 应用交付，复制到 android/app/src/main/assets/mobilerf.bin 后重建 APK。同步更新 iOS 时运行 ios/sync-assets.sh 并重建。不要使用 unsigned 文件。
- 仅启用 OTA 签名验证，未烧录硬件安全启动或防降级 eFuse。App 限制升级到较新版本。设备要求镜像完整、属于 mobilerf 工程并通过 ESP-IDF 签名验证。该策略不限制物理 USB 刷写。

## 传输与恢复

复用加密、认证且已绑定的 BLE 控制特征。状态 S 扩展到 20 字节，偏移 9 是升级协议 1，10 是槽号，11 起为版本。小端 O + 文件长度 u32 + SHA-256 开始。W + 偏移 u32 + 数据逐包写入非运行槽。K + 操作码 + 错误码 + 下个偏移 u32 在板端处理后返回。F 请求校验并提交。摘要、槽位或大小不一致会从零开始。设备端每 64 KiB 保存进度，断连或空闲超时释放写入句柄。

新固件首次启动检查 CC1101 初始化、BLE 广播和绑定记录后确认新槽。如果首次启动在确认前复位，ESP-IDF 引导程序会尝试回滚至先前有效槽。确认之后出现的业务问题不会触发自动回滚。保留 USB 恢复途径。

参考 [ESP-IDF 6.0.1 OTA](https://docs.espressif.com/projects/esp-idf/en/v6.0.1/esp32c3/api-reference/system/ota.html)。

## 联网验证

在 README 的 xcodebuild test 命令前加 `TEST_RUNNER_MOBILERF_ONLINE=1`，测试旧版本提示、手动检查、断开清理和真实 HTTPS 下载校验。默认跳过联网测试。
