import Foundation
import Security

/// This phone's player ID, kept outside the app's files.
///
/// The files (and the profile in them) travel with iCloud backups and phone-to-phone transfers, so two phones in
/// one family could end up with the same player ID and knock each other out of every game. A keychain item
/// marked "this device only" never leaves the phone: `AppModel` treats it as the truth and gives a phone whose
/// files came from another one a new ID.
struct DeviceIdentity {
    var load: @MainActor () -> UUID?
    /// False if the ID couldn't be stored.
    var save: @MainActor (UUID) -> Bool

    /// The real thing: a generic password item, readable after the first unlock, never synced or migrated.
    static let keychain = DeviceIdentity(
        load: {
            var result: CFTypeRef?
            let status = SecItemCopyMatching(
                item([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) as CFDictionary, &result)
            guard status == errSecSuccess, let data = result as? Data,
                  let text = String(data: data, encoding: .utf8) else { return nil }
            return UUID(uuidString: text)
        },
        save: { id in
            SecItemDelete(item() as CFDictionary)
            let added = item([
                kSecValueData: Data(id.uuidString.utf8),
                kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ])
            return SecItemAdd(added as CFDictionary, nil) == errSecSuccess
        })

    /// The keychain item's identity, plus `extra` attributes.
    private static func item(_ extra: [CFString: Any] = [:]) -> [CFString: Any] {
        let base: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "com.gchapiewski.stopapp.identity",
            kSecAttrAccount: "playerID",
            kSecAttrSynchronizable: false,
        ]
        return base.merging(extra) { $1 }
    }

    /// Keeps the ID in memory (tests, previews); starts with `id`.
    @MainActor static func inMemory(_ id: UUID? = nil) -> DeviceIdentity {
        final class Box { var id: UUID? }
        let box = Box()
        box.id = id
        return DeviceIdentity(load: { box.id }, save: { box.id = $0; return true })
    }
}
