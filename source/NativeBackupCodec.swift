import CommonCrypto
import CryptoKit
import Foundation
import Security

enum BackupError: Error {
    case format, password, encryption, capacity, storage
}

enum BackupCodec {
    static let maximumPasswordBytes = 1_024
    static let minimumPasswordCharacters = 12

    static func acceptsNewPassword(_ password: String) -> Bool {
        password.count >= minimumPasswordCharacters && password.utf8.count <= maximumPasswordBytes
    }

    static let maximumPayload = 16 * 1024 * 1024
    private static let signature = Data("KESEDAR-1".utf8)
    private static let saltSize = 16
    private static let overhead = signature.count + saltSize + 28
    static let maximumFile = maximumPayload + overhead

    static func seal(_ plain: Data, password: String) throws -> Data {
        guard plain.count <= maximumPayload else { throw BackupError.format }
        guard acceptsNewPassword(password) else { throw BackupError.password }
        var salt = Data(count: saltSize)
        let result = salt.withUnsafeMutableBytes { bytes in
            SecRandomCopyBytes(kSecRandomDefault, saltSize, bytes.baseAddress!)
        }
        guard result == errSecSuccess else { throw BackupError.encryption }
        let header = signature + salt
        let box = try AES.GCM.seal(plain, using: key(password, salt), authenticating: header)
        guard let combined = box.combined else { throw BackupError.encryption }
        return header + combined
    }

    static func open(_ file: Data, password: String) throws -> Data {
        guard file.count > overhead, file.count <= maximumFile,
              file.starts(with: signature) else { throw BackupError.format }
        let headerLength = signature.count + saltSize
        let header = Data(file.prefix(headerLength))
        let salt = Data(header.suffix(saltSize))
        let box = try AES.GCM.SealedBox(combined: file.dropFirst(headerLength))
        return try AES.GCM.open(box, using: key(password, salt), authenticating: header)
    }

    private static func key(_ password: String, _ salt: Data) throws -> SymmetricKey {
        let bytes = Array(password.utf8)
        guard !bytes.isEmpty, bytes.count <= maximumPasswordBytes else { throw BackupError.password }
        let keySize = 32
        var output = Data(count: keySize)
        let result = output.withUnsafeMutableBytes { out in
            salt.withUnsafeBytes { input in
                bytes.withUnsafeBytes { secret in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                        secret.baseAddress!.assumingMemoryBound(to: Int8.self), secret.count,
                        input.baseAddress!.assumingMemoryBound(to: UInt8.self), input.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000,
                        out.baseAddress!.assumingMemoryBound(to: UInt8.self), keySize)
                }
            }
        }
        guard result == kCCSuccess else { throw BackupError.encryption }
        return SymmetricKey(data: output)
    }
}


extension BackupCodec {
    // Portable transport version, independent of the logical snapshot schema.
    private static let streamMagic = Data("KESEDAR-2".utf8)
    private static let streamChunk = 512 * 1024
    static let maximumPortableFile: UInt64 = 8 * 1024 * 1024 * 1024
    private static let maxRecord = 16 * 1024 * 1024
    private static let overheadPerChunk = 28 // CryptoKit combined nonce and tag.
    private static let chunkPrefix = 5 // Frame kind and UInt32 length.
    private static let finalKind: UInt8 = 1
    private static let dataKind: UInt8 = 0

    static func writeStream(to destination: URL, password: String,
                            records: (_ append: (Data) throws -> Void) throws -> Void) throws {
        guard acceptsNewPassword(password) else { throw BackupError.password }
        let header = streamMagic + (try portableSalt())
        let key = try key(password, Data(header.suffix(saltSize)))
        try atomicFile(at: destination) { output in
            try output.write(contentsOf: header)
            var counter: UInt64 = 0
            var written = UInt64(header.count)
            var buffer = Data()
            buffer.reserveCapacity(streamChunk)
            func frame(_ kind: UInt8, _ bytes: Data) throws {
                try Task.checkCancellation()
                let prefix = Data([kind]) + be(UInt32(bytes.count))
                let box = try AES.GCM.seal(bytes, using: key, authenticating: header + be(counter) + prefix)
                guard let encrypted = box.combined else { throw BackupError.encryption }
                written += UInt64(prefix.count + encrypted.count)
                guard written <= maximumPortableFile else { throw BackupError.capacity }
                try output.write(contentsOf: prefix)
                try output.write(contentsOf: encrypted)
                counter += 1
            }
            func feed(_ bytes: Data) throws {
                var offset = bytes.startIndex
                while offset < bytes.endIndex {
                    let count = min(streamChunk - buffer.count, bytes.endIndex - offset)
                    buffer.append(contentsOf: bytes[offset..<(offset + count)])
                    offset += count
                    if buffer.count == streamChunk {
                        try frame(dataKind, buffer)
                        buffer.removeAll(keepingCapacity: true)
                    }
                }
            }
            try records { record in
                guard !record.isEmpty, record.count <= maxRecord else { throw BackupError.capacity }
                try feed(be(UInt32(record.count)))
                try feed(record)
            }
            if !buffer.isEmpty { try frame(dataKind, buffer) }
            // Required authenticated terminator; accepting EOF alone would allow
            // an incomplete set of complete, valid frames to look like a backup.
            try frame(finalKind, Data([0]))
        }
    }

    /// Returns the old JSON snapshot only for a legacy file. V2 hands verified
    /// records to a caller-owned staging model. Must not publish that model if this throws.
    static func readStream(from source: URL, password: String,
                           record: (Data) throws -> Void) throws -> Data? {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let magic = try exact(input, count: streamMagic.count)
        if magic == signature {
            // Read at most the old limit plus one byte; do not size an allocation from input metadata.
            let old = try input.read(upToCount: maximumFile + 1) ?? Data()
            guard old.count <= maximumFile - magic.count else { throw BackupError.capacity }
            return try open(magic + old, password: password)
        }
        guard magic == streamMagic else { throw BackupError.format }
        let salt = try exact(input, count: saltSize)
        let header = magic + salt
        let key = try key(password, salt)
        var counter: UInt64 = 0
        var read = UInt64(header.count)
        var buffer = Data()
        var cursor = 0
        var bodyLength: Int?
        while true {
            try Task.checkCancellation()
            let prefix = try exact(input, count: chunkPrefix)
            guard let kind = prefix.first else { throw BackupError.format }
            let length = try uint32(prefix.dropFirst())
            guard (kind == dataKind && (1...streamChunk).contains(length)) ||
                  (kind == finalKind && length == 1) else { throw BackupError.format }
            read += UInt64(chunkPrefix + length + overheadPerChunk)
            guard read <= maximumPortableFile else { throw BackupError.capacity }
            let combined = try exact(input, count: length + overheadPerChunk)
            let bytes = try AES.GCM.open(AES.GCM.SealedBox(combined: combined), using: key,
                                         authenticating: header + be(counter) + prefix)
            counter += 1
            if kind == finalKind {
                let trailing = try input.read(upToCount: 1) ?? Data()
                guard bytes == Data([0]), trailing.isEmpty, buffer.count == cursor,
                      bodyLength == nil else { throw BackupError.format }
                return nil
            }
            buffer.append(bytes)
            while true {
                if bodyLength == nil {
                    guard buffer.count - cursor >= 4 else { break }
                    let count = try uint32(buffer[cursor..<(cursor + 4)])
                    guard (1...maxRecord).contains(count) else { throw BackupError.capacity }
                    bodyLength = count
                    cursor += 4
                }
                guard let count = bodyLength, buffer.count - cursor >= count else { break }
                try record(Data(buffer[cursor..<(cursor + count)]))
                cursor += count
                bodyLength = nil
            }
            if cursor != 0 {
                buffer = Data(buffer.dropFirst(cursor))
                cursor = 0
            }
        }
    }

    /// Files providers need a reusable local copy so a bad password can be fixed
    /// without asking the user to choose the file again. Only encrypted bytes enter staging.
    static func stageEncrypted(from source: URL, to destination: URL) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let magic = try exact(input, count: signature.count)
        guard magic == signature || magic == streamMagic else { throw BackupError.format }
        let limit = magic == signature ? UInt64(maximumFile) : maximumPortableFile
        try atomicFile(at: destination) { output in
            try output.write(contentsOf: magic)
            var copied = UInt64(magic.count)
            while true {
                try Task.checkCancellation()
                guard let bytes = try input.read(upToCount: streamChunk), !bytes.isEmpty else { break }
                copied += UInt64(bytes.count)
                guard copied <= limit else { throw BackupError.capacity }
                try output.write(contentsOf: bytes)
            }
        }
    }

    private static func atomicFile(at destination: URL, write: (FileHandle) throws -> Void) throws {
        let manager = FileManager.default
        let scratch = destination.deletingLastPathComponent().appendingPathComponent(".part-" + UUID().uuidString)
        #if os(iOS)
        let attributes: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.complete, .posixPermissions: 0o600]
        #else
        let attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o600]
        #endif
        guard manager.createFile(atPath: scratch.path, contents: nil, attributes: attributes) else { throw BackupError.storage }
        defer { try? manager.removeItem(at: scratch) }
        let output = try FileHandle(forWritingTo: scratch)
        defer { try? output.close() }
        try write(output)
        try output.synchronize()
        try output.close()
        try manager.moveItem(at: scratch, to: destination) // Same-directory rename, no overwrite.
    }

    private static func exact(_ handle: FileHandle, count: Int) throws -> Data {
        var result = Data()
        while result.count < count {
            guard let next = try handle.read(upToCount: count - result.count), !next.isEmpty else { throw BackupError.format }
            result.append(next)
        }
        return result
    }

    private static func be<T: FixedWidthInteger>(_ value: T) -> Data {
        var encoded = value.bigEndian
        return withUnsafeBytes(of: &encoded) { Data($0) }
    }

    private static func uint32<T: DataProtocol>(_ bytes: T) throws -> Int {
        guard bytes.count == 4 else { throw BackupError.format }
        return Int(bytes.reduce(UInt32.zero) { ($0 << 8) | UInt32($1) })
    }

    private static func portableSalt() throws -> Data {
        var salt = Data(count: saltSize)
        let status = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, saltSize, $0.baseAddress!) }
        guard status == errSecSuccess else { throw BackupError.encryption }
        return salt
    }
}
