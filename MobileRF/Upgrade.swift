import CryptoKit
import Foundation

func versionCode(_ text: String) -> Int {
  let parts = text.split(separator: ".", omittingEmptySubsequences: false)
  guard parts.count == 3,
    parts.allSatisfy({ (1...2).contains($0.count) && $0.allSatisfy { $0.isASCII && $0.isNumber } })
  else { return -1 }
  return parts.reduce(0) { $0 * 100 + Int($1)! }
}
func field(_ bytes: ArraySlice<UInt8>) -> String {
  String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
}
struct Firmware {
  let bytes: Bytes, version: String, digest: Bytes
  init(_ url: URL) throws {
    try self.init(data: Data(contentsOf: url, options: .mappedIfSafe))
  }
  init(data: Data) throws {
    try check((8192...0x1f0000).contains(data.count) && data.count % 4096 == 0, "固件大小错误")
    let b = Bytes(data)
    try check(
      b[0] == 233 && b.number(12, 2) == 5 && field(b[80..<112]) == "mobilerf"
        && b[b.count - 4096] == 231, "需要带签名的 MobileRF ESP32-C3 镜像")
    version = field(b[48..<80])
    try check(versionCode(version) >= 0, "版本无效")
    bytes = b
    digest = Bytes(SHA256.hash(data: data))
  }
}
struct Upgrade {
  let image: Firmware
  var offset = 0, waiting: UInt8 = 0, until = 0, started = false, done = false
  mutating func next(_ limit: Int) throws -> Bytes {
    try check(limit >= 37 && waiting == 0 && !done)
    if !started {
      waiting = 79
      return [79] + le(image.bytes.count) + image.digest
    }
    if offset == image.bytes.count {
      waiting = 70
      return [70]
    }
    until = offset + min(limit - 5, 239, image.bytes.count - offset, 65536 - offset % 65536)
    waiting = 87
    return [87] + le(offset) + image.bytes[offset..<until]
  }
  mutating func ack(_ b: Bytes) throws {
    try check(b.count == 7 && b[0] == 75 && waiting != 0 && b[1] == waiting, "升级应答不匹配")
    try check(b[2] == 0, "设备拒绝升级，错误 \(b[2])")
    let pos = b.number(3)
    switch waiting {
    case 79:
      try check(pos < image.bytes.count && pos % 65536 == 0)
      started = true
    case 87: try check(pos == until)
    default:
      try check(pos == image.bytes.count)
      done = true
    }
    offset = pos
    waiting = 0
  }
}

private final class DirectLink: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}
extension Firmware {
  static func fetch(_ text: String) async throws -> Firmware {
    try await Firmware(data: fetchData(text, limit: 0x1f0000))
  }

  // URLSession streams the decompressed HTTP body. Cap the actual decoded size.
  static func fetchData(_ text: String, limit: Int) async throws -> Data {
    guard let url = URL(string: text), url.scheme?.lowercased() == "https", url.host != nil,
      url.user == nil, url.password == nil
    else { throw Failure("需要 HTTPS 固件直链") }
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 15
    config.timeoutIntervalForResource = 60
    config.requestCachePolicy = .reloadIgnoringLocalCacheData
    let session = URLSession(configuration: config, delegate: DirectLink(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    let (stream, response) = try await session.bytes(from: url)
    try check((response as? HTTPURLResponse)?.statusCode == 200, "需要 HTTP 200，不能重定向")
    try check(response.expectedContentLength <= limit, "文件过大")
    var data = Data()
    for try await byte in stream {
      try check(data.count < limit, "文件过大")
      data.append(byte)
    }
    return data
  }
}

struct FirmwareRelease: Decodable {
  private static let base = "https://www.tuneecu.vip/mobilerf/ota/"
  let model: String
  let version: String
  let size: Int
  let gzipSize: Int
  let sha256: String

  static func parse(_ data: Data) throws -> FirmwareRelease {
    try check(data.count <= 8192, "版本清单过大")
    let item = try JSONDecoder().decode(Self.self, from: data)
    try check(
      item.model == "mobilerf-esp32c3" && versionCode(item.version) >= 0
        && (8192...0x1f0000).contains(item.size) && item.size % 4096 == 0
        && (1...0x200000).contains(item.gzipSize)
        && item.sha256.count == 64 && item.sha256.allSatisfy { $0.isHexDigit }, "版本清单无效")
    return item
  }

  static func latest() async throws -> FirmwareRelease {
    try await parse(Firmware.fetchData(base + "latest.json", limit: 8192))
  }

  func newer(than current: String) -> Bool {
    versionCode(current) >= 0 && versionCode(version) > versionCode(current)
  }

  func verify(_ image: Firmware) throws -> Firmware {
    try check(
      image.version == version && image.bytes.count == size
        && image.digest.hex == sha256.uppercased(), "固件版本、大小或 SHA-256 不匹配")
    return image
  }

  func download() async throws -> Firmware {
    try await verify(Firmware.fetch(Self.base + "MobileRF-" + version + ".bin"))
  }
}
