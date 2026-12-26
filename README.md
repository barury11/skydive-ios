# Skydive Local na iPhone’a

Ta gałąź rozwija [Skydive dla iOS](https://github.com/JuanQuenga/skydive-ios) z [obsługą WireGuard](https://github.com/JuanQuenga/skydive-ios/pull/19). Rozpoznawanie polskich poleceń, analiza napisów, dobór gestów i odpowiedzi działają na telefonie. Nie trzeba logować się do ChatGPT ani uruchamiać komputera do obsługi sesji.

## Pierwsze uruchomienie

1. Pobierz unsigned IPA z [GitHub Actions](https://github.com/barury11/skydive-ios/actions/workflows/build-skydive.yml?query=branch%3Alocal%2Fiphone). Podpisz aplikację razem z jej frameworkami. Zostaw rozszerzenie SkydiveActivity, jeśli chcesz widzieć Live Activity. Ta wersja wymaga iOS 27, trybu dewelopera i fizycznego iPhone’a. Zachowuje identyfikator wcześniejszego buildu, więc po takim samym podpisaniu może go zastąpić.
2. Otwórz ustawienia w aplikacji i uruchom **Test mowy · Whisper PL**. Powiedz „Przewiń w dół”, zrób krótką pauzę i porównaj tekst z tym, co powiedziałeś. Do tego testu wystarczy mikrofon. Model mowy jest już w paczce.
3. Naciśnij **Pobierz Qwen3 0.6B**. Zostaw aplikację otwartą do zakończenia pobierania i weryfikacji ok. 639 MB. Wybierz **Sprawdź model**. Możesz to zrobić przed parowaniem. Bez Qwena nadal działają dosłowne komendy, przewijanie i czytanie napisów.
4. Włącz Wi-Fi, otwórz **Parowanie i WireGuard** i zezwól na dostęp do sieci lokalnej. Jeżeli nie masz profilu, użyj **Export to WireGuard**, zaimportuj go do [WireGuard](https://apps.apple.com/app/wireguard/id1441195209) i włącz tunel. Zastąpi on inny aktywny VPN. Nie udostępniaj profilu ani kodu parowania.
5. W razie potrzeby wybierz **Start pairing**. Gdy pojawi się sześć cyfr, przejdź do **Ustawień iOS → Prywatność i ochrona → Tryb dewelopera**, wybierz Skydive i wpisz kod. Po sprawdzeniu obrazu i dotyku wróć przyciskiem **Done**.
6. Wybierz **Mowa i tekst** oraz **Sterowanie**, rozpocznij sesję i potwierdź dostęp. Trzymaj odblokowany telefon pionowo. W trybie **Tylko odczyt** aplikacja nie uruchamia gestów.

## Pierwsze polecenia

| Powiedz | Co się stanie |
|---|---|
| Otwórz Zegar | Aplikacja użyje lokalnego połączenia z telefonem. Tak samo otwiera Mapy i Spotify. |
| Otwórz Zegar, a potem kliknij Stoper | Po otwarciu Zegara aplikacja wyszuka widoczny, jednoznaczny napis „Stoper”. |
| Otwórz Ustawienia | Aplikacja przejdzie na ekran główny i poszuka widocznej etykiety „Ustawienia”. |
| Przewiń w dół | Telefon przewinie otwartą aplikację bez uruchamiania Qwena. |
| Przeczytaj ekran | Usłyszysz rozpoznane napisy, jeśli masz włączone odpowiedzi głosowe. |
| Wybierz opcję zmiany jasności | Aplikacja sprawdzi słowa w nazwach. Gdy brakuje wyraźnego dopasowania, Qwen może zaproponować napis. Powiedz „kliknij” i jego nazwę, jeśli się zgadzasz. |
| O czym jest ten tekst? | Qwen odpowie na podstawie napisów z otwartej aplikacji. Pytanie samo nie uruchomi gestu. |
| Anuluj, Pauza lub Stop | Odpowiednio przerwij bieżące zadanie, wstrzymaj nasłuch lub zakończ sesję. |

Wypowiadaj krótkie polecenia. Po przerwie w głosie aplikacja rozpoznaje wypowiedź. Podczas mówienia asystenta lub rozpoznawania poprzedniej wypowiedzi użyj przycisku w Live Activity, żeby przerwać działanie. Dłuższe zadanie możesz podzielić na maksymalnie sześć poleceń połączonych słowami „a potem”. Gdy używasz samego tekstu, wyślij polecenie i przejdź do aplikacji w ciągu 15 sekund. iOS może ograniczyć czas działania w tle.

## Zakres działania i prywatność

- Sesja działa do jej zakończenia, utraty połączenia lub przerwania przez system. Przerwij ją przed otwieraniem banku, wpisywaniem haseł i przeglądaniem prywatnych danych. Obserwuj ekran. Filtry wrażliwych nazw i bieżącego obrazu nie wykrywają każdej sytuacji.
- Lokalny strumień obrazu dostarcza aktualne klatki. Vision odczytuje tekst na żądanie. Qwen otrzymuje tekst, nie analizuje wideo ani ikon bez podpisów. Model nie ma dostępu do dowolnych współrzędnych. Aplikacja ponownie sprawdza etykietę i położenie przed stuknięciem. Może się pomylić. Gest nie potwierdza uzyskania zamierzonego efektu.
- Mikrofon i obrazy nie są przesyłane do dostawcy AI. Podczas pobierania modelu aplikacja kontaktuje się z Hugging Face. Aplikacje otwierane poleceniami mogą korzystać z własnych usług. Historia rozmowy zostaje w pamięci, a dziennik ostatniej próby zawiera tylko etapy i czasy. Po awarii otwórz **Ustawienia → Dziennik sesji** przed następną próbą.
- [Whisper base Q5_1](https://huggingface.co/ggerganov/whisper.cpp/blob/main/ggml-base-q5_1.bin) i [whisper.cpp](https://github.com/ggml-org/whisper.cpp) służą do rozpoznawania polskiej mowy. [Qwen3 0.6B Q8_0](https://huggingface.co/Qwen/Qwen3-0.6B-GGUF) działa przez [llama.cpp](https://github.com/ggml-org/llama.cpp). Oba silniki pracują na CPU bez JIT. Większe obciążenie może zwiększyć zużycie baterii i pamięci.
- Lokalny wariant nie korzysta ze zdalnego logowania, zdalnej sesji ani WebRTC. Historyczne pliki oryginalnego projektu wyłączone z kompilacji pozostały dla porównania.

## Build for iPhone

Do samodzielnej kompilacji potrzebujesz Xcode 27, XcodeGen, Git, Pythona 3, ripgrep i Rust z rustup. Skonfiguruj własne identyfikatory w Config/Local.xcconfig. Wersja WireGuard nie zawiera rozszerzenia tunelu.

```sh
cp Config/Local.xcconfig.example Config/Local.xcconfig
SKYDIVE_TUNNEL=wireguard bash Scripts/build-macos.sh
```

Testy logiki uruchomisz przez `swift test` oraz `swift test --package-path Runtime`. Automatyczne testy na macOS sprawdzają też działanie silników na komputerze. Dokładność polskich transkrypcji, zachowanie w tle i miejsce dotyku sprawdź na iPhonie. W projekcie dostępne są [licencje silników i modelu mowy](Licenses/).

## Credits

Built on [cell-use](https://github.com/Raynan00/cell-use/tree/61871a1df2ffe9850c13b599318b6c4e4292daee), [DeviceHub](https://github.com/JaviSoto/device-hub-ios), [idevice](https://github.com/jkcoxson/idevice) and [WebRTC](https://github.com/stasel/WebRTC). The live connection follows [Freefall’s protocol notes](https://github.com/colonelpanic8/freefall/blob/main/docs/protocol.md).

The Skydive artwork comes from the ChatGPT Mac app. This project is independent of OpenAI. See [LICENSE](LICENSE), [NOTICE](NOTICE) and [third-party notices](THIRD_PARTY_NOTICES.md) for attribution.
