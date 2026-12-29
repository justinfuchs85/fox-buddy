import Foundation
import CryptoKit
import Security
import FoxBuddyKit

/// Keeps a sealed copy of the den in your own iCloud, so a new phone (or a reinstall) picks up where you
/// left off. Apple Health numbers are left out of it (they're read from Health again after a restore). The copy lives in iCloud key-value storage; the key that seals it lives in iCloud Keychain,
/// which is end-to-end encrypted, so only your own devices can open it.
///
/// Your changes here replace the copy as they are; a copy changed on another device (or found on a new
/// phone) is put together with this one without losing anything (`Ledger.merged`).
@MainActor
final class CloudBackup: ObservableObject {
    enum Status: Equatable {
        case off
        case noAccount                 // iCloud doesn't look signed in (the copy waits on the phone)
        case waitingForKey             // a backup is there, its key hasn't arrived from iCloud Keychain yet
        case backedUp(Date)
        case working
    }
    @Published private(set) var status: Status = .working

    static let enabledKey = "backup.icloud"
    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.enabledKey); objectWillChange.send(); if newValue { start() } else { status = .off } }
    }

    private let kvs = NSUbiquitousKeyValueStore.default
    /// Called with a copy of the den from iCloud to put together with this one.
    var onRemote: ((Ledger) -> Void)?
    private var observing = false
    private var pending: Task<Void, Never>?

    func start() {
        guard enabled else { status = .off; return }
        if !observing {
            observing = true
            NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                                   object: kvs, queue: .main) { [weak self] note in
                // (Never forget the key here: deleting it from iCloud Keychain would delete it everywhere.)
                Task { @MainActor in self?.pull() }
            }
        }
        kvs.synchronize()
        pull()
    }

    /// Reads the copy in iCloud, if there is one we can open, and hands it over to be merged.
    func pull() {
        guard enabled else { status = .off; return }
        guard let data = kvs.data(forKey: DenBackup.storeKey) else {
            status = signedIn ? .working : .noAccount
            return                                                   // nothing yet: the first push makes one
        }
        guard let key = BackupKey.load(), DenBackup.sealedWith(data) == DenBackup.keyID(key) else {
            status = .waitingForKey; return
        }
        guard let remote = try? DenBackup.open(data, key: key) else { status = .waitingForKey; return }
        status = .backedUp(stampedAt ?? Date())
        onRemote?(remote)
    }

    /// Replaces the copy in iCloud with this den, a few seconds after the last change.
    private var lastPushed: Ledger?
    func push(_ ledger: Ledger) {
        guard enabled, ledger != lastPushed else { return }
        pending?.cancel()
        pending = Task { [ledger] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self.write(ledger)
        }
    }

    private func write(_ ledger: Ledger) {
        let existing = kvs.data(forKey: DenBackup.storeKey)
        let key: SymmetricKey
        if let k = BackupKey.load() { key = k }
        else if existing == nil, let k = BackupKey.create() { key = k }       // the very first backup
        else { status = .waitingForKey; return }                              // never overwrite one we can't open
        if let e = existing, let id = DenBackup.sealedWith(e), id != DenBackup.keyID(key) {
            status = .waitingForKey; return
        }
        guard let sealed = try? DenBackup.seal(ledger.withoutHealthNumbers, key: key) else { return }
        kvs.set(sealed, forKey: DenBackup.storeKey)
        lastPushed = ledger
        let now = Date()
        kvs.set(now.timeIntervalSince1970, forKey: DenBackup.storeKey + ".at")
        kvs.synchronize()
        status = signedIn ? .backedUp(now) : .noAccount              // kept on the phone until iCloud is there
    }

    /// A hint for the settings screen only (it's also nil with iCloud Drive off, while key-value storage
    /// can still work), so it never stops a write.
    private var signedIn: Bool { FileManager.default.ubiquityIdentityToken != nil }

    private var stampedAt: Date? {
        let t = kvs.double(forKey: DenBackup.storeKey + ".at")
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    /// Settings › Backup › Delete the iCloud Copy: the copy and its key, gone from iCloud on every device
    /// (backup is turned off too, or the next change would make a new one).
    func deleteCopy() {
        pending?.cancel()
        UserDefaults.standard.set(false, forKey: Self.enabledKey)
        kvs.removeObject(forKey: DenBackup.storeKey)
        kvs.removeObject(forKey: DenBackup.storeKey + ".at")
        kvs.synchronize()
        BackupKey.forget()
        lastPushed = nil
        status = .off
        objectWillChange.send()
    }

    /// For when the old key is gone for good (iCloud Keychain was off on the old phone): starts a new
    /// backup from this den, replacing the one nobody can open.
    func startOver(with ledger: Ledger) {
        BackupKey.forget()
        kvs.removeObject(forKey: DenBackup.storeKey)
        _ = BackupKey.create()
        write(ledger)
    }
}

/// The backup key, in iCloud Keychain (synchronizable), so your other devices get it end-to-end encrypted.
enum BackupKey {
    private static let base: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "foxbuddy.backup",
        kSecAttrAccount as String: "den key",
        kSecAttrSynchronizable as String: kCFBooleanTrue as Any,
    ]

    static func load() -> SymmetricKey? {
        var q = base
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data, d.count == 32 else { return nil }
        return SymmetricKey(data: d)
    }

    static func create() -> SymmetricKey? {
        let key = DenBackup.newKey()
        var q = base
        q[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemDelete(base as CFDictionary)
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess ? key : nil
    }

    static func forget() { SecItemDelete(base as CFDictionary) }
}
