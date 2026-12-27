import CryptoKit
import Foundation

/// The file exists only after opt-in. No screenshot, prompt, profile or
/// arbitrary object graph can enter the encoded representation.
struct TextHistoryArchive {
    struct Record: Codable {
        let id: UUID
        let date: Date
        let source, translation, provider, model, language: String
    }

    let file: URL
    let key: (_ creating: Bool) throws -> SymmetricKey

    static var local: Self {
        Self(file: URL.applicationSupportDirectory.appendingPathComponent("Capin/TextHistory/v1.data")) { creating in
            if let value = try KeychainStore.historyKey(), let bytes = Data(base64Encoded: value), bytes.count == 32 {
                return SymmetricKey(data: bytes)
            }
            guard creating else { throw CocoaError(.fileReadNoPermission) }
            let fresh = SymmetricKey(size: .bits256)
            try KeychainStore.saveHistoryKey(fresh.withUnsafeBytes { Data($0).base64EncodedString() })
            return fresh
        }
    }

    func read() throws -> [Record]? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let box = try AES.GCM.SealedBox(combined: Data(contentsOf: file))
        let data = try AES.GCM.open(box, using: key(false))
        return try JSONDecoder().decode([Record].self, from: data)
    }

    func write(_ records: [Record], creating: Bool = false) throws {
        let data = try JSONEncoder().encode(records)
        guard let encrypted = try AES.GCM.seal(data, using: key(creating)).combined else {
            throw CocoaError(.fileWriteUnknown)
        }
        let directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try encrypted.write(to: file, options: creating ? .withoutOverwriting : .atomic)
    }

    func delete() throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CocoaError(.fileWriteNoPermission)
        }
        try FileManager.default.removeItem(at: file)
    }
}
