import CryptoKit
import Foundation

/// An X25519 key pair as raw 32-byte values.
public struct X25519KeyPair: Sendable {
    /// The 32-byte private scalar. Store it in the Keychain, never in plain files.
    public let privateKey: Data
    /// The 32-byte public key.
    public let publicKey: Data

    /// Generates a fresh random key pair.
    public static func generate() -> X25519KeyPair {
        let key = Curve25519.KeyAgreement.PrivateKey()
        return X25519KeyPair(
            uncheckedPrivateKey: key.rawRepresentation,
            publicKey: key.publicKey.rawRepresentation
        )
    }

    /// Restores a key pair from a stored 32-byte private key.
    /// - Throws: `KeyError.invalidLength` when the key is not 32 bytes.
    public init(privateKey: Data) throws {
        guard privateKey.count == 32 else {
            throw KeyError.invalidLength(expected: 32, actual: privateKey.count)
        }
        let key = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Data(privateKey))
        self.privateKey = key.rawRepresentation
        self.publicKey = key.publicKey.rawRepresentation
    }

    private init(uncheckedPrivateKey: Data, publicKey: Data) {
        self.privateKey = uncheckedPrivateKey
        self.publicKey = publicKey
    }
}

/// Crypto primitives from PROTOCOL.md, on top of CryptoKit.
enum Crypto {
    /// X25519. Fails with `HandshakeError.weakKey` when the output is all zeros
    /// (low-order peer point) or CryptoKit rejects the public key.
    static func dh(privateKey: Data, publicKey: Data) throws -> Data {
        let shared: Data
        do {
            let priv = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: privateKey)
            let pub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: publicKey)
            let secret = try priv.sharedSecretFromKeyAgreement(with: pub)
            shared = secret.withUnsafeBytes { Data($0) }
        } catch {
            throw HandshakeError.weakKey
        }
        guard shared.count == 32, !shared.allSatisfy({ $0 == 0 }) else { throw HandshakeError.weakKey }
        return shared
    }

    /// HKDF-SHA256 (RFC 5869). An empty salt means 32 zero bytes.
    static func hkdf(ikm: Data, salt: Data, info: Data, length: Int) -> Data {
        let effectiveSalt = salt.isEmpty ? Data(count: 32) : salt
        let key = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: ikm),
            salt: effectiveSalt,
            info: info,
            outputByteCount: length
        )
        return key.withUnsafeBytes { Data($0) }
    }

    static func hmac(key: Data, message: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: key)))
    }

    static func sha256(_ data: Data) -> Data {
        Data(SHA256.hash(data: data))
    }
}
