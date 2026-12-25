# Skydive · sesje z planu ChatGPT na iPhonie

**Gałąź codex/iphone-live · iOS 27 · build 78**

![Skydive](Docs/Brand/skydive.webp)

**[Instalacja i pierwsza rozmowa po polsku](Docs/plan-iphone.md)** · [Kompilacje IPA](https://github.com/barury11/skydive-ios/actions/workflows/build-skydive.yml?query=branch%3Acodex%2Fiphone-live) · [Wersja z oryginalną usługą](https://github.com/barury11/skydive-ios/tree/main)

Ta gałąź zachowuje lokalną obsługę iPhone’a, WireGuard i Live Activity. Sesja korzysta z wybranego modelu udostępnionego przez plan ChatGPT. Telefon obsługuje głos, wybiera zrzuty i wykonuje gesty. Do obsługi sesji wystarczy iPhone z internetem. Aplikacja jest niezależnym projektem i nie ma gwarancji zgodności z oficjalnym Skydive.

## Build for iPhone

GitHub Actions packages an unsigned WireGuard IPA with the Live Activity extension by default. To build locally on macOS, use Xcode 27, XcodeGen, Git, Python 3, ripgrep and Rust via rustup.

```sh
git clone --branch codex/iphone-live https://github.com/barury11/skydive-ios.git
cd skydive-ios
cp Config/Local.xcconfig.example Config/Local.xcconfig
# Set the team and bundle identifier in Config/Local.xcconfig for local signing.
SKYDIVE_TUNNEL=wireguard bash Scripts/build-macos.sh
bash Scripts/test-login.sh
open SkydiveWireGuard.xcodeproj
```

## Implementation

- [LiveSession](Examples/CellUseDemo/LiveSession.swift) owns the conversation, device session, ordered screen decisions, interruption and stop handling.
- [LiveVoice](Examples/CellUseDemo/LiveVoice.swift) handles speech recognition, the microphone meter, and spoken replies.
- [LiveVision](Examples/CellUseDemo/LiveVision.swift) prepares a JPEG for the selected model. [LiveTurn](Sources/CellUse/LiveTurn.swift) limits actions and compares views before input.
- [Tests](Tests/CellUseTests/LiveTurnTests.swift) cover stale decisions, exact shortcut matching, read-only mode and screen changes. The device build checks for legacy transport references and required permissions. Test real audio, screen control and latency on an iPhone.
- [Original upstream project](https://github.com/JuanQuenga/skydive-ios) and [protocol comparison](Docs/skydive-live-codex.md). The original WebRTC transport is excluded from this app target.

## Credits

The upstream client was built on [cell-use](https://github.com/Raynan00/cell-use/tree/61871a1df2ffe9850c13b599318b6c4e4292daee), [DeviceHub](https://github.com/JaviSoto/device-hub-ios), [idevice](https://github.com/jkcoxson/idevice) and [WebRTC](https://github.com/stasel/WebRTC). Its original live connection followed [Freefall’s protocol notes](https://github.com/colonelpanic8/freefall/blob/main/docs/protocol.md).

The Skydive artwork comes from the ChatGPT Mac app. This project is independent of OpenAI. See [LICENSE](LICENSE), [NOTICE](NOTICE) and [third-party notices](THIRD_PARTY_NOTICES.md) for attribution.
