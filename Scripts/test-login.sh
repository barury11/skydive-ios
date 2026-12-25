#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat >"$tmp/check.swift" <<'SWIFT'
import Foundation
@main struct Check {
    @MainActor static func main() async throws {
        let session = try BrowserLogin()
        let url = session.authorizeURL(client:"fixture")
        let fields = URLComponents(url:url,resolvingAgainstBaseURL:false)!.queryItems!
        func value(_ key:String) -> String { fields.first { $0.name == key }!.value! }
        precondition(url.host == "auth.openai.com")
        precondition(value("code_challenge_method") == "S256" && value("code_challenge").count == 43)
        precondition(value("redirect_uri") == BrowserLogin.redirect)
        let plan = session.planURL(hostID:"urn:uuid:fixture",clientID:nil)
        let items = URLComponents(url:plan,resolvingAgainstBaseURL:false)!.queryItems!
        let params = Dictionary(uniqueKeysWithValues:items.map { ($0.name,$0.value ?? "") })
        precondition(plan.host == "auth.openai.com" && plan.path == "/api/accounts/authorize")
        precondition(params["client_id"] == "dynamic_agent_client")
        precondition(params["scope"]?.contains("chatgpt.tokens.use.direct") == true)
        precondition(params["nonce"] == session.planNonce && params["state"] == value("state"))
        precondition(params["resource"] == "https://api.openai.com/v1")
        precondition(params["redirect_uri"] == BrowserLogin.redirect)
        precondition(params["code_challenge"] == value("code_challenge"))
        let returning = session.planURL(hostID:"urn:uuid:fixture",clientID:"saved")
        precondition(!returning.absoluteString.contains("agent_name_hint"))
        let state = value("state")
        let watchdog = Task {
            try await Task.sleep(for:.seconds(8))
            fatalError("Loopback timed out")
        }
        let grant = try await session.wait {
            Task {
                for (token,code) in [("unrelated","wrong"),(state,"fixture")] {
                    let callback = URL(string:BrowserLogin.redirect+"?state="+token+"&code="+code+"&client_id=test-"+code)!
                    _ = try? await URLSession.shared.data(from:callback)
                }
            }
        }
        watchdog.cancel()
        precondition(grant == "fixture" && session.callbackClientID == "test-fixture")
        print("Browser sign-in loopback and state checks passed")
    }
}
SWIFT
swiftc -swift-version 6 Examples/CellUseDemo/{GlideAccount,AccountUsage,BrowserLogin}.swift "$tmp/check.swift" -o "$tmp/check"
"$tmp/check"
