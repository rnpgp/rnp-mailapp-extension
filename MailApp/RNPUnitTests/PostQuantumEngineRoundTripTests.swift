//
//  PostQuantumEngineRoundTripTests.swift
//  RNPUnitTests
//
//  End-to-end post-quantum coverage for the librnp build the app
//  resolves through swift-librnp (issue #209). librnp 0.19.0 ships the
//  RFC 9980 composites (code points 30-44) and enables the RFC 9580
//  crypto-refresh by default, so these tests pin down what the app's
//  key-generation path produces and what the armor looks like:
//
//  - The engine's hybrid PQ template (ML-DSA-65+ED25519 primary with a
//    ML-KEM-768+X25519 encryption subkey) generates, persists and
//    reloads with the RFC 9980 algorithm names.
//  - A composite primary signs, and the signature verifies.
//  - A message encrypted to the hybrid subkey decrypts.
//  - Armored version 6 public keys carry no CRC24 checksum footer.
//  - The algorithm names librnp 0.18.x announced
//    (ML-KEM-768+ECDH-P256, SLH-DSA-SHA2, ...) are gone.
//  - The classical default (Ed25519) still signs and encrypts.
//

import XCTest
import MailSecurityEngine
import Librnp

final class PostQuantumEngineRoundTripTests: XCTestCase {

    private static let userid = "PQ Mail <pq@mail.test>"
    private static let password = "password"
    private let message = Data("mail app post-quantum round trip".utf8)

    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rnp-pq-engine-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        tempDir = nil
        super.tearDown()
    }

    private func skipUnlessPostQuantumIsAvailable() throws {
        try XCTSkipUnless(
            Rnp.hasPostQuantumSupport,
            "the linked librnp does not carry the post-quantum composites"
        )
    }

    /// An unprotected signing primary, mirroring the keygen JSON the
    /// engine uses without the passphrase protection block.
    private func makeRnpWithSigningKey(_ algorithm: String) throws -> (Rnp, RnpKey) {
        let rnp = try Rnp(password: Self.password)
        try rnp.generateKey(
            json: """
            {
                "primary": {
                    "type": "\(algorithm)",
                    "userid": "\(Self.userid)",
                    "usage": ["sign"],
                    "expiration": 0
                }
            }
            """
        )
        return (rnp, try rnp.requireKey(Self.userid))
    }

    // MARK: - App key-generation path

    /// The engine's hybrid PQ template (KeyAlgorithm.hybridPQ) must
    /// produce an RFC 9980 composite that reloads from the keyring with
    /// the 0.19.0 algorithm names.
    func testKeyManagerGeneratesHybridPQKeyWithRFC9980Algorithms() throws {
        try skipUnlessPostQuantumIsAvailable()

        let km = try KeyManager(directory: tempDir, password: Self.password)
        let info = try km.generateKey(
            userID: Self.userid,
            algorithm: .hybridPQ,
            expirationSeconds: 0
        )
        XCTAssertFalse(info.fingerprint.isEmpty)

        // Reload from disk the way the extension does after a restart.
        let reloaded = try KeyManager(directory: tempDir, password: Self.password)
        let keys = try reloaded.listKeys()
        XCTAssertTrue(
            keys.contains { $0.fingerprint == info.fingerprint },
            "the generated hybrid PQ key must survive a keyring reload"
        )

        try reloaded.withRnp { rnp in
            let key = try rnp.requireKey(info.fingerprint, type: .fingerprint)
            XCTAssertEqual(try key.algorithm, "ML-DSA-65+ED25519")
            let subkey = try XCTUnwrap(try key.subkeys.first)
            XCTAssertEqual(try subkey.algorithm, "ML-KEM-768+X25519")
        }
    }

    // MARK: - Signing and verification

    func testMLDSASignsAndVerifies() throws {
        try skipUnlessPostQuantumIsAvailable()

        let (rnp, key) = try makeRnpWithSigningKey("ML-DSA-65+ED25519")
        XCTAssertEqual(try key.algorithm, "ML-DSA-65+ED25519")
        let signature = try rnp.signDetached(message, with: key)
        XCTAssertNoThrow(
            try rnp.verifyDetached(signature: signature, data: message),
            "ML-DSA-65+ED25519 signature did not verify"
        )

        var tampered = message
        tampered[0] ^= 0xFF
        XCTAssertThrowsError(
            try rnp.verifyDetached(signature: signature, data: tampered)
        )
    }

    /// The conservative policy template (SLH-DSA-SHAKE-128s, the name
    /// librnp 0.19.0 uses — SLH-DSA-SHA2 is gone) generates, persists a
    /// classical ECDH encryption subkey, and signs.
    func testConservativeSLHDSAKeyGeneratesAndSigns() throws {
        try skipUnlessPostQuantumIsAvailable()

        let rnp = try Rnp(password: Self.password)
        try rnp.generateKey(json: Rnp.conservativePQKeyGenJSON(userid: Self.userid))
        let key = try rnp.requireKey(Self.userid)
        XCTAssertEqual(try key.algorithm, "SLH-DSA-SHAKE-128s")
        XCTAssertEqual(try key.subkeys.first?.algorithm, "ECDH")

        let signature = try rnp.signDetached(message, with: key)
        XCTAssertNoThrow(
            try rnp.verifyDetached(signature: signature, data: message),
            "SLH-DSA-SHAKE-128s signature did not verify"
        )
    }

    // MARK: - Encryption and decryption

    func testMLKEMEncryptsAndDecrypts() throws {
        try skipUnlessPostQuantumIsAvailable()

        let rnp = try Rnp(password: Self.password)
        try rnp.generateKey(
            json: Rnp.postQuantumKeyGenJSON(
                userid: Self.userid,
                signingAlgorithm: "ML-DSA-65+ED25519",
                encryptionAlgorithm: "ML-KEM-768+X25519"
            )
        )
        let key = try rnp.requireKey(Self.userid)
        let encrypted = try rnp.encrypt(message, for: [key], armored: true)
        XCTAssertTrue(
            String(decoding: encrypted, as: UTF8.self).contains("BEGIN PGP MESSAGE")
        )
        XCTAssertEqual(try rnp.decrypt(encrypted), message)
    }

    // MARK: - RFC 9580 armor expectations

    /// librnp 0.19.0 generates version 6 keys under the crypto-refresh
    /// defaults, and armored version 6 objects carry no CRC24 checksum
    /// footer (RFC 9580). If this turns red the app either lost the
    /// crypto-refresh default or gained a stale armor assumption.
    func testArmoredV6PublicKeyHasNoCRC24Footer() throws {
        let rnp = try Rnp(password: Self.password)
        try rnp.generateKey(json: Rnp.ed25519KeyGenJSON(userid: Self.userid))
        let exported = try rnp.requireKey(Self.userid).exportKey()
        let armored = String(decoding: exported, as: UTF8.self)
        XCTAssertTrue(armored.contains("BEGIN PGP PUBLIC KEY BLOCK"))
        XCTAssertFalse(
            armored.range(of: "\n=") != nil,
            "armored version 6 keys must not carry a CRC24 checksum footer"
        )
    }

    // MARK: - Identifier migration

    /// The algorithm names librnp 0.18.x announced were replaced in
    /// 0.19.0 (RFC 9980 code points 30-44). A resolved binary that still
    /// accepts the old names means the app picked up a stale framework.
    func testResolvedLibrnpRejectsRemoved018AlgorithmNames() throws {
        try skipUnlessPostQuantumIsAvailable()

        XCTAssertFalse(Rnp.supportsPublicKeyAlgorithm("SLH-DSA-SHA2"))
        XCTAssertFalse(Rnp.supportsPublicKeyAlgorithm("ML-KEM-768+ECDH-P256"))
        XCTAssertFalse(Rnp.supportsPublicKeyAlgorithm("ML-DSA-65+ECDSA-P256"))
        XCTAssertTrue(Rnp.supportsPublicKeyAlgorithm("ML-KEM-768+X25519"))
        XCTAssertTrue(Rnp.supportsPublicKeyAlgorithm("ML-DSA-65+ED25519"))
        XCTAssertTrue(Rnp.supportsPublicKeyAlgorithm("SLH-DSA-SHAKE-128s"))
    }

    // MARK: - Classical regression

    /// The app's default generation path (KeyAlgorithm.ed25519) must
    /// keep working unchanged: sign, verify, encrypt, decrypt. The key
    /// is generated protected (the engine's template) and unlocked
    /// explicitly — the passphrase provider is not exercised, mirroring
    /// the upstream engine tests.
    func testClassicalEd25519StillSignsAndEncrypts() throws {
        let km = try KeyManager(directory: tempDir, password: Self.password)
        let info = try km.generateKey(
            userID: Self.userid,
            algorithm: .ed25519,
            expirationSeconds: 0
        )

        try km.withRnp { rnp in
            let key = try rnp.requireKey(info.fingerprint, type: .fingerprint)
            XCTAssertTrue(try key.isProtected, "the engine template protects the primary")
            XCTAssertTrue(key.unlock(password: Self.password), "unlock must succeed")
            let signed = try rnp.sign(message, with: key)
            XCTAssertEqual(try rnp.verify(signed), message)
            let encrypted = try rnp.encrypt(message, for: [key])
            XCTAssertEqual(try rnp.decrypt(encrypted), message)
        }
    }
}
