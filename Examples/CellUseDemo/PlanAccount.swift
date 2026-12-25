import Foundation
import Security
import Observation
import CellUse

private struct PlanVault: Codable {
    struct Credential: Codable {
        let access: String
        let refresh: String?
        let identity: String
        let expires: Date
    }
    struct Account: Codable, Identifiable {
        let id: String
        let subject: String
        let email: String?
        var credential: Credential?
        var label: String { (email ?? "ChatGPT") + " · " + id.suffix(6) }
    }
    var accounts: [Account] = []
    var active: String?
    var host = "urn:uuid:" + UUID().uuidString.lowercased()

    private static var query: [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:(Bundle.main.bundleIdentifier ?? "Skydive") + ".plan.v1",
         kSecAttrAccount as String:"accounts"]
    }
    static func read() throws -> Self {
        var q = query
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary,&item)
        if status == errSecItemNotFound {
            let initial = Self()
            try initial.write()
            return initial
        }
        guard status == errSecSuccess, let bytes = item as? Data else {
            throw GlideError("Odblokuj iPhone’a, aby otworzyć pęk kluczy.")
        }
        return try JSONDecoder().decode(Self.self,from:bytes)
    }
    func write() throws {
        let values: [String:Any] = [kSecValueData as String:try JSONEncoder().encode(self),
            kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(Self.query as CFDictionary,values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(Self.query.merging(values) { _,v in v } as CFDictionary,nil)
        }
        guard status == errSecSuccess else { throw GlideError("Nie udało się zapisać sesji w pęku kluczy.") }
    }
}

@MainActor @Observable final class PlanAccount {
    struct Model: Decodable, Identifiable {
        let slug: String
        let display_name: String
        let visibility: String
        var id: String { slug }
    }
    private struct Catalog: Decodable { let models: [Model] }
    private struct Tokens: Decodable {
        let access_token: String
        let refresh_token: String?
        let id_token: String?
        let scope: String?
        let expires_in: Double?
    }
    private var vault = PlanVault()
    private var renewing = false
    private(set) var ready = false
    private(set) var models: [Model] = []
    var selected = "" {
        didSet {
            if let id = vault.active, !selected.isEmpty {
                UserDefaults.standard.set(selected,forKey:"live.model." + id)
            }
        }
    }
    var browserURL: URL?
    var saved: [(id:String,label:String)] { vault.accounts.map { ($0.id,$0.label) } }
    var currentID: String? { vault.active }
    private var current: PlanVault.Account? { vault.accounts.first { $0.id == vault.active } }
    var label: String? { current?.label }
    var signedIn: Bool { current?.credential != nil }
    private let resource = "https://api.openai.com/v1"
    private let scope = "chatgpt.tokens.use.direct"

    func load() throws {
        vault = try PlanVault.read()
        ready = true
    }

    private func persist(_ next: PlanVault) throws {
        try next.write()
        vault = next
    }

    private func exchange(_ fields: [String:String]) async throws -> Tokens {
        let endpoint = URL(string:"https://auth.openai.com/api/accounts/oauth/token")!
        let data = try await PlanHTTP.post(endpoint,fields:fields)
        let token = try JSONDecoder().decode(Tokens.self,from:data)
        guard !token.access_token.isEmpty else { throw PlanStream.Failure.authorization }
        if let scopeList = token.scope {
            guard scopeList.components(separatedBy:" ").contains(scope) else { throw PlanStream.Failure.unavailable }
        }
        return token
    }

    func login(existing: String? = nil) async throws {
        guard ready, !renewing else { throw PlanStream.Failure.authorization }
        let browser = try BrowserLogin()
        let url = browser.planURL(hostID:vault.host,clientID:existing)
        defer { browserURL = nil }
        let code = try await browser.wait { self.browserURL = url }
        browserURL = nil
        try Task.checkCancellation()
        guard let id = browser.callbackClientID ?? existing, id != "dynamic_agent_client",
              !id.isEmpty, id.utf8.count <= 256, existing == nil || existing == id
        else { throw PlanStream.Failure.authorization }
        let token = try await exchange(["client_id":id, "grant_type":"authorization_code",
            "code":code, "code_verifier":browser.verifier, "resource":resource,
            "redirect_uri":BrowserLogin.redirect])
        guard token.scope != nil, let jwt = token.id_token else { throw PlanStream.Failure.unavailable }
        let (subject,email) = try await PlanIdentity.verify(jwt,client:id,nonce:browser.planNonce)
        try Task.checkCancellation()
        let credentials = PlanVault.Credential(access:token.access_token,refresh:token.refresh_token,
            identity:jwt,expires:Date().addingTimeInterval(token.expires_in ?? 1800))
        var next = vault
        if let index = next.accounts.firstIndex(where:{ $0.id == id }) {
            guard next.accounts[index].subject == subject else { throw PlanStream.Failure.authorization }
            next.accounts[index].credential = credentials
        } else {
            guard existing == nil else { throw PlanStream.Failure.authorization }
            next.accounts.append(.init(id:id,subject:subject,email:email,credential:credentials))
        }
        next.active = id
        try persist(next)
        models = []
        selected = ""
    }

    func access() async throws -> String {
        guard let account = current, let old = account.credential, !renewing else {
            throw PlanStream.Failure.authorization
        }
        if old.expires.timeIntervalSinceNow > 90 { return old.access }
        guard let refresh = old.refresh else { throw PlanStream.Failure.authorization }
        renewing = true
        defer { renewing = false }
        let tokens = try await exchange(["client_id":account.id,"grant_type":"refresh_token",
            "refresh_token":refresh,"resource":resource])
        var next = vault
        guard let i = next.accounts.firstIndex(where:{ $0.id == account.id }),
              next.active == account.id, next.accounts[i].credential?.refresh == refresh
        else { throw PlanStream.Failure.authorization }
        next.accounts[i].credential = .init(access:tokens.access_token,refresh:tokens.refresh_token ?? refresh,
            identity:old.identity,expires:Date().addingTimeInterval(tokens.expires_in ?? 1800))
        try persist(next)
        return tokens.access_token
    }

    func listModels() async throws {
        let bearer = try await access()
        var request = URLRequest(url:URL(string:resource + "/models")!)
        request.setValue("Bearer " + bearer,forHTTPHeaderField:"Authorization")
        let data = try await PlanHTTP.fetch(request)
        models = try JSONDecoder().decode(Catalog.self,from:data).models.filter { $0.visibility == "list" && !$0.slug.isEmpty }
        guard let first = models.first else { throw PlanStream.Failure.unavailable }
        let last = UserDefaults.standard.string(forKey:"live.model." + (vault.active ?? ""))
        if !models.contains(where:{ $0.slug == selected }) {
            selected = models.first(where: { $0.slug == last })?.slug ?? first.slug
        }
    }

    func logout() async throws -> Bool {
        guard let id = vault.active, let i = vault.accounts.firstIndex(where:{ $0.id == id }) else { return true }
        let refresh = vault.accounts[i].credential?.refresh
        var next = vault
        next.accounts[i].credential = nil
        next.active = nil
        try persist(next)
        selected = ""
        models = []
        guard let refresh else { return true }
        for attempt in 0..<2 {
            do {
                let info = try await PlanIdentity.discover()
                guard let url = info.revocation_endpoint, PlanIdentity.trusted(url) else { return false }
                _ = try await PlanHTTP.post(url,fields:["token":refresh,"token_type_hint":"refresh_token","client_id":id])
                return true
            } catch {
                if Task.isCancelled || attempt == 1 { return false }
                try? await Task.sleep(for:.seconds(1))
            }
        }
        return false
    }
}
