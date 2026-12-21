import Foundation
import Security

/// A signed token (a JWT) as an OAuth provider issues it, checked here and nowhere else. Only RS256 is accepted: the algorithm a token names
/// for itself is never taken on trust (`none`, and a key used as a shared secret, are the old ways in), and a key under 2048 bits is not used.
nonisolated enum JWT {
    struct Parts: Sendable {
        let header: [String: JSONValue]
        let claims: [String: JSONValue]
        let signedBytes: Data
        let signature: Data
    }

    enum Failure: Error, Equatable, Sendable {
        case malformed
        case unsupportedAlgorithm(String)
        case unknownKey(String)
        case badKey
        case badSignature
        case expired
        case notYetValid
        case wrongIssuer(String)
        case wrongAudience
        case noSubject

        /// What to tell the person, who has to work out why a provider's token was not taken.
        var reason: String {
            switch self {
            case .malformed: "the token is not a signed token"
            case .unsupportedAlgorithm(let a): "the token is signed with “\(a)”, and only RS256 is accepted"
            case .unknownKey(let kid): "the token is signed with a key (“\(kid)”) the provider does not publish"
            case .badKey: "the provider's key could not be used"
            case .badSignature: "the token's signature is wrong"
            case .expired: "the token has expired"
            case .notYetValid: "the token is not valid yet"
            case .wrongIssuer(let issuer): "the token is from “\(issuer)”, not the provider set in Settings"
            case .wrongAudience: "the token is not for this server (its audience is not the address given to the provider)"
            case .noSubject: "the token names no one"
            }
        }
    }

    static func parse(_ token: String) -> Parts? {
        let segments = token.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 3, let header = base64URL(String(segments[0])), let payload = base64URL(String(segments[1])), let signature = base64URL(String(segments[2])),
              let h = JSONValue.parse(header)?.object, let c = JSONValue.parse(payload)?.object else { return nil }
        return Parts(header: h, claims: c, signedBytes: Data((segments[0] + "." + segments[1]).utf8), signature: signature)
    }

    static func base64URL(_ text: String) -> Data? {
        var s = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        s += String(repeating: "=", count: (4 - s.count % 4) % 4)
        return Data(base64Encoded: s)
    }

    /// Whether the signature is the key's and the claims are the ones wanted: issued by `issuer`, for one of `audiences`, not expired
    /// (a minute of clock difference is allowed), and about someone.
    static func verify(_ token: String, keys: [String: JWK], issuer: String, audiences: Set<String>, now: Date, leeway: TimeInterval = 60) -> Result<[String: JSONValue], Failure> {
        guard let parts = parse(token) else { return .failure(.malformed) }
        let algorithm = parts.header["alg"]?.string ?? ""
        guard algorithm == "RS256" else { return .failure(.unsupportedAlgorithm(algorithm)) }
        let kid = parts.header["kid"]?.string ?? ""
        guard let jwk = keys[kid] ?? (keys.count == 1 && kid.isEmpty ? keys.values.first : nil) else { return .failure(.unknownKey(kid)) }
        guard let key = jwk.secKey else { return .failure(.badKey) }
        var error: Unmanaged<CFError>?
        guard SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, parts.signedBytes as CFData, parts.signature as CFData, &error) else { return .failure(.badSignature) }

        let claims = parts.claims
        guard let tokenIssuer = claims["iss"]?.string, tokenIssuer == issuer else { return .failure(.wrongIssuer(claims["iss"]?.string ?? "nobody")) }
        let given: [String] = claims["aud"]?.string.map { [$0] } ?? claims["aud"]?.array?.compactMap(\.string) ?? []
        guard given.contains(where: audiences.contains) else { return .failure(.wrongAudience) }
        guard let expiry = claims["exp"].flatMap(Self.seconds) else { return .failure(.expired) }
        if now.timeIntervalSince1970 > expiry + leeway { return .failure(.expired) }
        if let notBefore = claims["nbf"].flatMap(Self.seconds), now.timeIntervalSince1970 < notBefore - leeway { return .failure(.notYetValid) }
        guard let subject = claims["sub"]?.string, !subject.isEmpty else { return .failure(.noSubject) }
        return .success(claims)
    }

    private static func seconds(_ value: JSONValue) -> TimeInterval? {
        switch value {
        case .int(let i): TimeInterval(i)
        case .double(let d): d
        default: nil
        }
    }
}

/// A public RSA key, as a provider's key set publishes it.
nonisolated struct JWK: Equatable, Sendable {
    let kid: String
    let modulus: Data
    let exponent: Data

    /// The RSA keys of a JWKS document (`{"keys": [...]}`), by key id. Keys of other kinds, or too short, are left out.
    static func keys(in data: Data) -> [String: JWK] {
        var found: [String: JWK] = [:]
        for key in JSONValue.parse(data)?["keys"]?.array ?? [] {
            guard key["kty"]?.string == "RSA", let n = key["n"]?.string.flatMap(JWT.base64URL), let e = key["e"]?.string.flatMap(JWT.base64URL),
                  n.count >= 256, key["use"]?.string ?? "sig" == "sig" else { continue }
            let kid = key["kid"]?.string ?? ""
            found[kid] = JWK(kid: kid, modulus: n, exponent: e)
        }
        return found
    }

    /// The key as the system takes it: a PKCS #1 `RSAPublicKey`, a sequence of the modulus and the exponent.
    var secKey: SecKey? {
        let body = Self.integer(modulus) + Self.integer(exponent)
        let der = Data([0x30] + Self.length(body.count) + body)
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
        return SecKeyCreateWithData(der as CFData, attributes as CFDictionary, nil)
    }

    private static func integer(_ value: Data) -> [UInt8] {
        var bytes = Array(value.drop(while: { $0 == 0 }))
        if bytes.isEmpty { bytes = [0] }
        if bytes[0] >= 0x80 { bytes.insert(0, at: 0) }
        return [0x02] + length(bytes.count) + bytes
    }

    private static func length(_ n: Int) -> [UInt8] {
        n < 0x80 ? [UInt8(n)] : n <= 0xFF ? [0x81, UInt8(n)] : [0x82, UInt8(n >> 8), UInt8(n & 0xFF)]
    }
}
