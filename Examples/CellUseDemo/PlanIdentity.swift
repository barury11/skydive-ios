import Foundation
import Security
import CellUse

private final class NoPlanRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum PlanHTTP {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 45
        return URLSession(configuration: config, delegate: NoPlanRedirects(), delegateQueue: nil)
    }()

    static func fetch(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, data.count < 2_000_000 else { throw PlanStream.Failure.invalid }
        guard http.statusCode == 200 else { throw PlanStream.failure(data, status: http.statusCode) }
        return data
    }

    static func post(_ url: URL, fields: [String: String]) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let safe = CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let body = fields.map { key,value in
            key + "=" + (value.addingPercentEncoding(withAllowedCharacters: safe) ?? "")
        }.joined(separator:"&")
        request.httpBody = Data(body.utf8)
        return try await fetch(request)
    }
}

/// A distinct public-client registration. Never use a Skydive token for plan requests.
enum PlanIdentity {
    struct Discovery: Decodable {
        let issuer: String
        let jwks_uri: URL
        let revocation_endpoint: URL?
    }
    static func trusted(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "auth.openai.com" && url.port == nil &&
        url.user == nil && url.password == nil
    }
    static func discover() async throws -> Discovery {
        let url = URL(string:"https://auth.openai.com/.well-known/openid-configuration")!
        let data = try await PlanHTTP.fetch(URLRequest(url: url))
        let doc = try JSONDecoder().decode(Discovery.self,from:data)
        guard doc.issuer == "https://auth.openai.com", trusted(doc.jwks_uri) else { throw invalid }
        return doc
    }

    private static let invalid = GlideError("Nie udało się potwierdzić tożsamości konta. Zaloguj się ponownie.")
    private static func decode(_ value: String) throws -> Data {
        var s = value.replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/")
        s += String(repeating:"=",count:(4-s.count%4)%4)
        guard let d = Data(base64Encoded:s), !d.isEmpty else { throw invalid }
        return d
    }

    // SecKey accepts a DER PKCS#1 public key. Only encode the two public JWK integers.
    private static func element(_ tag: UInt8, _ bytes: Data) -> Data {
        var n = bytes.count
        var length = [UInt8]()
        repeat { length.insert(UInt8(n & 255),at:0); n >>= 8 } while n > 0
        if bytes.count >= 128 { length.insert(0x80 | UInt8(length.count),at:0) }
        return Data([tag]+length) + bytes
    }
    private static func integer(_ bytes: Data) -> Data {
        element(2, (bytes.first ?? 0) >= 128 ? Data([0]) + bytes : bytes)
    }

    static func verify(_ jwt: String, client: String, nonce: String) async throws -> (String,String?) {
        let sections = jwt.components(separatedBy:".")
        guard sections.count == 3, jwt.utf8.count < 65536,
              let header = try JSONSerialization.jsonObject(with: decode(sections[0])) as? [String:Any],
              header["alg"] as? String == "RS256", let kid = header["kid"] as? String, !kid.isEmpty,
              header["crit"] == nil else { throw invalid }
        let doc = try await discover()
        let bytes = try await PlanHTTP.fetch(URLRequest(url:doc.jwks_uri))
        guard let jwks = try JSONSerialization.jsonObject(with:bytes) as? [String:Any],
              let keys = jwks["keys"] as? [[String:Any]] else { throw invalid }
        let matches = keys.filter { $0["kid"] as? String == kid }
        guard matches.count == 1, let k = matches.first, k["kty"] as? String == "RSA",
              k["use"] == nil || k["use"] as? String == "sig",
              k["alg"] == nil || k["alg"] as? String == "RS256",
              k["key_ops"] == nil || (k["key_ops"] as? [String])?.contains("verify") == true,
              let n = k["n"] as? String, let e = k["e"] as? String else { throw invalid }
        let modulus = try decode(n)
        guard (256...1024).contains(modulus.count) else { throw invalid }
        let der = try element(48, integer(modulus) + integer(decode(e)))
        let attrs = [kSecAttrKeyType as String:kSecAttrKeyTypeRSA,
                     kSecAttrKeyClass as String:kSecAttrKeyClassPublic] as CFDictionary
        let message = Data((sections[0]+"."+sections[1]).utf8)
        let signature = try decode(sections[2])
        guard let key = SecKeyCreateWithData(der as CFData,attrs,nil),
              SecKeyVerifySignature(key,.rsaSignatureMessagePKCS1v15SHA256,message as CFData,signature as CFData,nil)
        else { throw invalid }
        let now = Date().timeIntervalSince1970
        guard let claims = try JSONSerialization.jsonObject(with:decode(sections[1])) as? [String:Any],
              claims["iss"] as? String == doc.issuer, claims["nonce"] as? String == nonce,
              let sub = claims["sub"] as? String, !sub.isEmpty,
              let exp = claims["exp"] as? Double, exp > now,
              let iat = claims["iat"] as? Double, iat <= now+10,
              (claims["nbf"] as? Double ?? 0) <= now+10 else { throw invalid }
        let aud = claims["aud"] as? [String] ?? [claims["aud"] as? String ?? ""]
        guard aud.contains(client), (aud.count == 1 && claims["azp"] == nil) || claims["azp"] as? String == client
        else { throw invalid }
        return (sub, claims["email"] as? String)
    }
}
