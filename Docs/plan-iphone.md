# Sesja na iPhonie z planem ChatGPT

Gałąź **codex/iphone-live** jest niezależnym wariantem klienta iOS. Wersja 81 korzysta z publicznego Responses API na podstawie zgody udzielonej podczas logowania. Po skonfigurowaniu telefonu nie wymaga działającego komputera ani własnego klucza API. Wymaga internetu, modelu obsługującego obrazy i konta z dostępem do tej integracji. Korzystanie z modelu może zużywać plan lub kredyty zgodnie z ustawieniami ChatGPT.

## Instalacja i pierwsza rozmowa

1. Na [stronie kompilacji](https://github.com/barury11/skydive-ios/actions/workflows/build-skydive.yml?query=branch%3Acodex%2Fiphone-live) wybierz najnowszy udany build z gałęzi **codex/iphone-live**. W sekcji Artifacts pobierz **Skydive-PlanLive-81-WireGuard-unsigned.ipa**. Aplikacja i rozszerzenie korzystają z SDK iOS 27. Do pobrania może być potrzebne zalogowanie na GitHubie.
2. Podpisz IPA w SideInstallerze. Zachowaj rozszerzenie **SkydiveActivity**. Wersja WireGuard ma tylko to rozszerzenie. Jeśli aktualizujesz poprzednią wersję, użyj tego samego identyfikatora aplikacji i zespołu podpisującego. Podpisanie z tym samym identyfikatorem może zastąpić poprzednią instalację. W razie potrzeby ponownie zaloguj się i sparuj telefon.
3. Na fizycznym iPhonie z iOS 27 włącz Wi-Fi i tryb deweloperski. Ustaw telefon pionowo. W aplikacji wybierz **Continue with ChatGPT**, zaloguj się na stronie OpenAI i zatwierdź dostęp do planu. Wybierz na ekranie głównym model obsługujący obrazy. Lista pochodzi z konta. Model wybrany ostatnio jest zapamiętany dla danego logowania.
4. Włącz profil Skydive w WireGuard. Jeśli go nie masz, otwórz **Ustawienia → Konfiguracja telefonu → Export to WireGuard**, zaimportuj i włącz tunel. Wróć do aplikacji, zezwól na dostęp do sieci lokalnej i wykonaj parowanie. Gdy pojawi się sześciocyfrowy kod, przejdź do **Ustawienia iOS → Prywatność i ochrona → Tryb deweloperski** i wybierz parowanie ze Skydive. Szczegóły opisuje [instrukcja WireGuard](wireguard.md).
5. Wybierz **Tylko odczyt**, wybierz **Rozpocznij sesję** i zezwól na mikrofon oraz rozpoznawanie mowy. Po pojawieniu się napisu **Słucham** przejdź do Kalkulatora. Wpisz liczbę i zapytaj „Jaką liczbę widzisz?”. Kiedy asystent skończy mówić, zapytaj „A ile to razy dwa?”. Drugie pytanie sprawdza ciągłość rozmowy.
6. Wróć do aplikacji przez Live Activity. W widoku rozmowy sprawdzisz liczbę zapytań, obrazów i gestów oraz czas ostatniej odpowiedzi modelu. Po zakończeniu sesji wybierz **Auto**, ponownie uruchom sesję i w Kalkulatorze powiedz „Stuknij cyfrę siedem”. Sam sprawdź wynik. Dopiero po tej próbie wypróbuj zadania wieloetapowe.

## W czasie sesji

| Co chcesz osiągnąć | Jak to zrobić |
| --- | --- |
| Zapytać o aktualny ekran | Przejdź do innej aplikacji i zadaj pytanie. Na ekranie samego asystenta pytania są wysyłane bez zrzutu. |
| Przerwać obliczenia lub ruchy | Powiedz „Anuluj” albo wybierz **Przerwij**. Nowa rozpoznana wypowiedź również przerywa oczekujące zadanie. Gest wysłany wcześniej może już zostać wykonany. |
| Przerwać odczytywanie odpowiedzi | Naciśnij **Przerwij** w aplikacji lub rozwiniętej Dynamic Island. Podczas odczytu rozpoznawanie mowy jest wyciszane, by syntezator nie wydawał sam sobie poleceń. |
| Zatrzymać udostępnianie | Powiedz „Pauza”. Wznów w aplikacji. „Stop” kończy całą sesję. Jest też czerwony przycisk na ekranie blokady i w rozwiniętej Dynamic Island. |
| Użyć szybkiego polecenia | Przy włączonym sterowaniu powiedz „Ekran główny”, „Otwórz Zegar”, „Otwórz Spotify” lub „Otwórz Mapy”. W innej aplikacji działają „Przewiń w dół”, „Przewiń w górę”, „Przesuń w lewo” i „Przesuń w prawo”. Te dokładne polecenia są obsługiwane lokalnie po transkrypcji. |
| Wykonać kilka kroków | Wybierz **Auto** i powiedz, jaki wynik chcesz uzyskać. Model ocenia ekran po każdym ruchu i sam kończy zadanie. Możesz powiedzieć „Przerwij” lub użyć przycisku w aplikacji albo w Live Activity. Jeśli ikona jest niewidoczna, otwórz aplikację ręcznie. |
| Śledzić krótkie zdarzenie | W ustawieniach włącz polecenie **Obserwuj**. Będąc w innej aplikacji, powiedz np. „Obserwuj, kiedy skończy się odliczanie”. Aplikacja czeka na znaczącą zmianę obrazu do ok. 30 sekund i wysyła maksymalnie 5 obrazów z tego polecenia. Oczekiwanie na odpowiedź modelu może wydłużyć ten czas. Ten tryb nie wykonuje gestów. |
| Pracować bez głosu | Wyłącz mikrofon w ustawieniach przed rozpoczęciem. Po wpisaniu i wysłaniu polecenia przełącz aplikację w ciągu 15 sekund. Przy włączonym mikrofonie możesz też pisać, zaznaczając **Zaczekaj na przełączenie po wpisaniu**. |

## Ograniczenia i prywatność

- **Głos.** Domyślnie rozpoznawanie mowy odbywa się na urządzeniu. Dostępność polskiego zależy od iPhone’a i zainstalowanych zasobów. Możesz osobno zezwolić na sieciowe rozpoznawanie przez Apple, jeśli lokalne jest niedostępne. Jeśli mikrofon lub rozpoznawanie nie działają, sprawdź uprawnienia, użyj testu mikrofonu lub trybu tekstowego. Sesja rozpoznaje również inne słyszalne głosy. Używaj jej w spokojnym miejscu.
- **Ekran.** Aplikacja korzysta z najnowszych lokalnych zrzutów. Do OpenAI wysyła tekst, krótki kontekst i wybrane pełne obrazy ekranu, także z powiadomieniami. Drobne zmiany poza celem, takie jak animacja miniatury, mogą być pominięte. Gdy cel lub układ się zmieni, aplikacja odrzuca niewykonany gest i do dwóch razy na zadanie pyta model o nową decyzję. To może zużyć dodatkowy limit. Porównanie obrazu może przeoczyć zmianę, więc obserwuj ekran. Nie otwieraj podczas sesji haseł, płatności, prywatnych danych ani ekranów z nieodwracalnymi operacjami.
- **Rozmowa.** Model dostaje do 8 poprzednich wpisów. Aplikacja trzyma w pamięci maksymalnie 40 wpisów rozmowy. Opcja ukrywania odpowiedzi dotyczy Live Activity. Aby zachować ciszę, osobno wyłącz czytanie na głos. Odpowiedzi i obrazy mogą zawierać pomyłki.
- **Sterowanie.** Po pierwszej instalacji wybrany jest tryb **Auto**. Przed rozpoczęciem sesji potwierdź zgodę na sterowanie. Po aktualizacji aplikacja zachowuje zapisany wybór **Tylko odczyt**. Wpisywanie działa tylko dla dosłownego fragmentu polecenia do 32 drukowalnych znaków ASCII w aktywnym polu. Aplikacja blokuje powtórzenie bezskutecznego gestu. W razie zapętlenia zatrzymuje sterowanie najpóźniej po 24 ruchach albo po 2 minutach pracy modelu nad zadaniem. Wróć do aplikacji, aby zmienić model lub tryb po zakończeniu sesji.
- **Czas.** System może ograniczyć działanie w tle, zwłaszcza w trybie tekstowym. Live Activity pokazuje stan sesji. Obraz nie płynie bez przerwy do modelu. Rozpoznawanie mowy, łącze, wybrany model i kolejne decyzje wpływają na opóźnienie. W historii widać osobno czas przygotowania obrazu, czas odpowiedzi modelu i liczbę ponownych ocen. W ustawieniach domyślnie włączone jest **Szybsze sterowanie**. W trybie Auto zmniejsza dłuższy bok obrazu do maksymalnie 1152 pikseli i ustawia niższy poziom rozumowania w wybranych modelach. Wyłącz je, jeśli AI pomija szczegóły. Tryby odczytu i obserwacji zachowują poprzednie ustawienia jakości.
- **Dostęp.** Przy błędzie logowania lub wyczerpaniu limitu zakończ sesję, sprawdź [użycie w ChatGPT](https://chatgpt.com/settings/usage) i dostęp do planu w przestrzeni roboczej. Test tekstowy potwierdza tylko działanie tekstu. Jeśli model nie analizuje obrazu, spróbuj innego dostępnego modelu. Brak automatycznego przełączenia na inne rozliczenie.

[Logowanie z planem ChatGPT](https://developers.openai.com/siwc/token-sharing-open-source) · [Możliwości i ograniczenia](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations) · [Analiza oryginalnego klienta](skydive-live-codex.md)

## Gdy start sesji zostanie przerwany

Po ponownym otwarciu aplikacji wejdź w **Ustawienia → Dziennik sesji**. Zanim spróbujesz ponownie, wybierz **Kopiuj dziennik**. Pierwsza linia zawiera numer zainstalowanego buildu i SDK. Dziennik zachowuje na telefonie do 32 nazw zdarzeń i czas od początku ostatniej próby, również po zwykłym błędzie i po zakończeniu sesji. Możesz go usunąć ręcznie. Do odczytania dziennika nie trzeba się ponownie logować.

Przy następnym starcie lub teście głosu aplikacja zaczyna nowy dziennik. Brak wpisu o zakończeniu sesji może też wynikać z ręcznego zamknięcia. Dziennik pomaga zawęzić przyczynę, ale nie zawiera stosu wywołań z systemowego raportu awarii.

W **Ustawieniach → Test głosu bez obrazu** możesz sprawdzić mikrofon i dyktowanie bez połączenia z modelem i bez udostępniania ekranu. Aby osobno sprawdzić obraz, wyłącz **Mikrofon** i **Live Activity**, wybierz **Tylko odczyt** i rozpocznij sesję. Jeśli aplikacja nadal się zamyka, zachowaj dziennik tej próby. Przed kolejnymi testami włączaj funkcje pojedynczo.
