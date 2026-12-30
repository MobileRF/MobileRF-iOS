# MobileRF 0.3.0 配置说明

从 [徐良 2026 东莞](Shared/dongguan.json) 复制修改。JSON 文件为 UTF-8，整数使用十进制，HEX 字段不带 0x 和空格。导入后不会直接启动射频。每个场次保存完整模板快照。

## 字段

|字段|取值与说明|
|---|---|
|version|1|
|name、template|场次名称、模板名称。artist、city、year 是可选元数据|
|radio.frequency|Hz，387000000–464000000，1000 Hz 步进。实际发射还受硬件和当地许可限制|
|radio.modulation、rate|OOK 或二电平 ASK 支持 9600、38400，2-FSK 和 GFSK 支持 9600。ASK 使用关断和开启两个幅度。CC1101 异步模式，符号时长由 encoding 控制|
|radio.frameIntervalUs|帧起点间隔 3000–500000 微秒，至少容纳最长帧和结束段。定时误差受中断和负载影响|
|radio.repeat|0 持续，1–255 为本次连续发射的总帧数。不会因手机更新颜色而重新计数|
|encoding.type、bitOrder|PWM、PPM、Manchester、NRZ。MSB 或 LSB，LSB 反转每个字节内部的位序，末尾不足 8 位时仅反转有效位|
|encoding.zero、one|两段时间，单位微秒。PWM、PPM 为高、低时长。Manchester 和 NRZ 两个数组需相同且两段等长，Manchester 的 0 为低高，1 为高低，NRZ 两段同电平|
|encoding.periodNs|默认 0，按两段时间相加。非零时以纳秒指定固定位周期，第二段由周期扣除第一段得到，累计相位取整|
|encoding.stop|可选结束脉冲，格式为高低时间对，省略或 [0,0] 禁用。每段 10–15000 微秒，板端在低电平期间完成 RMT 队列并等待下一帧|
|lighting.groups、brightness|1–16 个分区，初始亮度 0–15。界面按 24 位 RGB 编辑，预览按实际协议量化|
|lighting.colorFormat|RGB444、RGB565、RGB888、GRB、GRB888、GRB444、INDEX。GRB 为 GRB888 的别名|
|lighting.palette|INDEX 需要 2–256 个六位 RGB HEX 字符串，首项为 000000。编码取欧氏距离最近颜色，索引宽度为所需最少位数|
|commands|可选。名称到完整逻辑帧 HEX 的映射，最多 16 个，与普通帧等长，含已经计算好的校验。灯控页独立确认后单帧发送，不自动执行|

## frame 数组

按以下字段的实际顺序拼接，最多 512 个有效位。最坏情况下从帧头到最后的高电平结束不得超过 200 ms。未满字节的尾部在 HEX 存储和校验时右补零，发射时忽略填充位。

- constant、address、preamble、sync 采用 hex 字符串，每位十六进制字符占 4 bit。接收端逐位匹配。
- groupColors 必须恰好出现一次，按区号从小到大拼接。count 和 bitsPerGroup 可省略，显式配置时必须与 lighting 一致。
- sequence 的 bits 可设为 1–24，默认 8。直播时从 0 开始，手机在更新颜色或心跳续期时递增，板端重复同一帧时保持。回放保留原值。
- checksum 默认从第 0 字节到该字段之前，startByte 和 length 以字节为单位。支持 XOR8、SUM8（别名 SUM）、CRC8（多项式 0x07，初值 0）、CRC16（CCITT-FALSE，0x1021，初值 0xFFFF）和 NONE。CRC 无反射、无末异或，16 位校验高字节在前。多字段校验按顺序计算。

## 开发验证

在[固件仓库](https://github.com/MobileRF/MobileRF-Firmware)根目录运行 `python3 tests/check_wave.py` 比对 286 帧现场样本与旧版 RMT 符号。在 android 构建 assembleDebug 和 assembleDebugAndroidTest，将两个 APK 安装到测试模拟器后执行 `adb shell am instrument -w org.mobilerf.test/org.mobilerf.Check`。组合测试覆盖 7 种颜色表示、4 种编码和两种位序。实物响应仅在原 PWM81 场次观察过。

BLE v3 仍使用同一服务和加密绑定。V 消息头为 31 字节，小端。依次为操作码、频率 kHz u32、功率索引 u8、调制档 u8、线码 u8、位数 u16、零一结束共六个 u16、周期 ns u32、帧间隔 μs u32、重复次数 u8，后接空口位序数据。U 后接同样长度的数据。手机侧组帧校验，固件检查时长、帧长、频率和功率档。切后台、断连、心跳超时、按下 BOOT 均会停止发射。

## 433 MHz 发射功率

从 0.4.2 起，V[5] 的索引 0 到 7 分别对应 −30、−20、−15、−10、0、+5、+7、+10 dBm。PATABLE 字节依次为 12、0E、1D、34、60、84、C8、C0（十六进制）。旧固件仅支持 0 到 2。非法索引拒绝启动，R[5] 仍为接收配置编号。OOK 关断电平保持为零。功率参考 [TI CC1101 数据表第 60 页](https://www.ti.com/lit/ds/symlink/cc1101.pdf#page=60)，其他频点与实际模组的输出可能偏离标称值。
