import Flutter
import Foundation
import Security

/// The key pair of this installation. The private half is made inside the Secure Enclave and can't be read out.
/// Where there is no Secure Enclave, like a simulator, the key stays in the Keychain of this device only.
final class InstallKey {
  private let tag = Data("com.invosplit.appdeck_sdk.install_key".utf8)
  private var secret: SecKey?
  private var hardware = false

  struct Failed: LocalizedError {
    let errorDescription: String?
  }

  func read(reset: Bool, software: Bool) throws -> [String: Any] {
    if reset { forget() }
    if secret == nil { load() }
    if secret == nil && !software { secret = try? make(enclave: true) }
    if secret == nil { secret = try make(enclave: false) }
    guard let secret, let open = SecKeyCopyPublicKey(secret), let raw = SecKeyCopyExternalRepresentation(open, nil) as Data?, raw.count == 65 else {
      throw Failed(errorDescription: "The key can't be read")
    }
    return ["x": FlutterStandardTypedData(bytes: raw.subdata(in: 1..<33)), "y": FlutterStandardTypedData(bytes: raw.subdata(in: 33..<65)), "hardware": hardware]
  }

  /// The signature in DER form, over the SHA-256 of the data.
  func sign(_ data: Data) throws -> Data {
    if secret == nil { _ = try read(reset: false, software: false) }
    var error: Unmanaged<CFError>?
    guard let secret, let out = SecKeyCreateSignature(secret, .ecdsaSignatureMessageX962SHA256, data as CFData, &error) as Data? else {
      throw error?.takeRetainedValue() ?? Failed(errorDescription: "Signing failed") as Error
    }
    return out
  }

  private var query: [String: Any] {
    [kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: tag, kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom]
  }

  private func forget() {
    secret = nil
    SecItemDelete(query as CFDictionary)
  }

  private func load() {
    var found: CFTypeRef?
    var ask = query
    ask[kSecReturnRef as String] = true
    guard SecItemCopyMatching(ask as CFDictionary, &found) == errSecSuccess, let found else { return }
    let key = found as! SecKey
    secret = key
    let details = SecKeyCopyAttributes(key) as? [String: Any]
    hardware = details?[kSecAttrTokenID as String] as? String == kSecAttrTokenIDSecureEnclave as String
  }

  private func make(enclave: Bool) throws -> SecKey {
    var error: Unmanaged<CFError>?
    var own: [String: Any] = [kSecAttrIsPermanent as String: true, kSecAttrApplicationTag as String: tag]
    var ask: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits as String: 256]
    if enclave {
      guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, &error) else {
        throw error!.takeRetainedValue()
      }
      own[kSecAttrAccessControl as String] = access
      ask[kSecAttrTokenID as String] = kSecAttrTokenIDSecureEnclave
    } else {
      own[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    }
    ask[kSecPrivateKeyAttrs as String] = own
    guard let key = SecKeyCreateRandomKey(ask as CFDictionary, &error) else { throw error!.takeRetainedValue() }
    hardware = enclave
    return key
  }
}
