import Foundation
import Security

@objc(BensonKeychainProtocol) protocol KeychainProtocol {
    func perform(_ operation: String, account: String, value: String?, reply: @escaping (Int32, String?) -> Void)
}

enum KeychainBridge {
    static let appID = "com.kenveroworks.benson"
    static let serviceID = appID + ".keychain"
    static let signer = Bundle.main.object(forInfoDictionaryKey: "BensonKeychainSigner") as? String

    static func requirement(identifier: String, fingerprint: String) -> String? {
        guard fingerprint.utf8.count == 40, fingerprint.allSatisfy(\.isHexDigit) else { return nil }
        return "identifier \"\(identifier)\" and certificate leaf = H\"\(fingerprint)\""
    }

    enum Operation: String { case metadata, load, authorize, save, delete }

    static func request(_ operation: Operation, _ account: KeychainStore.Account, value: String? = nil) -> (OSStatus, String?) {
        guard let signer, let requirement = requirement(identifier: serviceID, fingerprint: signer) else {
            return (errSecNotAvailable, nil)
        }
        let connection = NSXPCConnection(serviceName: serviceID)
        connection.setCodeSigningRequirement(requirement)
        connection.remoteObjectInterface = NSXPCInterface(with: KeychainProtocol.self)
        connection.resume()
        defer { connection.invalidate() }
        let remote = connection.synchronousRemoteObjectProxyWithErrorHandler { _ in } as? KeychainProtocol
        var result: (OSStatus, String?) = (errSecNotAvailable, nil)
        remote?.perform(operation.rawValue, account: account.rawValue, value: value) { result = ($0, $1) }
        return result
    }
}
