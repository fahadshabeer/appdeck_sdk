import Flutter
import UIKit

/// The parts of the SDK only the phone itself can do: its key, its details and small private files.
public class AppdeckSdkPlugin: NSObject, FlutterPlugin {
  private let key = InstallKey()
  private let worker = DispatchQueue(label: "appdeck_sdk", qos: .userInitiated)

  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "appdeck_sdk", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(AppdeckSdkPlugin(), channel: channel)
  }

  /// Signing and files can take a moment, so they never run on the screen's own thread.
  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    if call.method == "info" { return result(info()) }
    worker.async {
      let out: Any?
      do {
        out = try self.answer(call.method, args)
      } catch {
        out = FlutterError(code: "appdeck", message: error.localizedDescription, details: nil)
      }
      DispatchQueue.main.async { result(out) }
    }
  }

  private func answer(_ method: String, _ args: [String: Any]) throws -> Any? {
    switch method {
    case "key":
      return try key.read(reset: args["reset"] as? Bool ?? false, software: args["software"] as? Bool ?? false)
    case "sign":
      let data = (args["data"] as? FlutterStandardTypedData)?.data ?? Data()
      return FlutterStandardTypedData(bytes: try key.sign(data))
    case "read":
      return try? String(contentsOf: file(args), encoding: .utf8)
    case "write":
      let place = try file(args)
      guard let text = args["text"] as? String else {
        try? FileManager.default.removeItem(at: place)
        return true
      }
      try Data(text.utf8).write(to: place, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
      return true
    default:
      return FlutterMethodNotImplemented
    }
  }

  /// A folder that is left out of backups, so a copied phone always registers as a new one.
  private func file(_ args: [String: Any]) throws -> URL {
    guard let name = args["name"] as? String, name.range(of: "^[a-z_]{1,30}$", options: .regularExpression) != nil else {
      throw InstallKey.Failed(errorDescription: "Bad file name")
    }
    let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    var folder = base.appendingPathComponent("appdeck", isDirectory: true)
    if !FileManager.default.fileExists(atPath: folder.path) {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try? folder.setResourceValues(values)
    }
    return folder.appendingPathComponent(name + ".json")
  }

  private func info() -> [String: Any] {
    var system = utsname()
    uname(&system)
    let machine = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? machine
    let bundle = Bundle.main
    #if DEBUG
      let debug = true
    #else
      let debug = false
    #endif
    return [
      "os": "ios",
      "os_version": UIDevice.current.systemVersion,
      "device": model,
      "brand": "Apple",
      "version": bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
      "package": bundle.bundleIdentifier ?? "",
      "country": (Locale.current as NSLocale).object(forKey: .countryCode) as? String ?? "",
      "language": String((Locale.preferredLanguages.first ?? "").prefix { $0 != "-" && $0 != "_" }),
      "debug": debug,
    ]
  }
}
