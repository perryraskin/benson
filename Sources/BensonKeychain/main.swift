import Foundation
import Security

final class KeychainService: NSObject, NSXPCListenerDelegate, KeychainProtocol {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard let signer = KeychainBridge.signer,
              let requirement = KeychainBridge.requirement(identifier: KeychainBridge.appID, fingerprint: signer) else { return false }
        connection.setCodeSigningRequirement(requirement)
        connection.exportedInterface = NSXPCInterface(with: KeychainProtocol.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func perform(_ operation: String, account: String, value: String?, reply: @escaping (Int32, String?) -> Void) {
        guard let account = KeychainStore.Account(rawValue: account),
              let action = KeychainBridge.Operation(rawValue: operation) else {
            return reply(errSecParam, nil)
        }
        let result = KeychainStore.local(action, account, value: value)
        reply(result.0, result.1)
    }
}

let listener = NSXPCListener.service()
let service = KeychainService()
listener.delegate = service
listener.resume()
