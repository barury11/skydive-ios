# Zadania z planu ChatGPT na iPhonie

Wersja 77 dodaje osobny tryb obok sesji Skydive. Korzysta z publicznego Responses API i zgody na korzystanie z planu ChatGPT dla projektów open source. Telefon łączy się bezpośrednio z OpenAI. Komputer i klucz API nie są potrzebne. Model działa w chmurze.

## Pierwsze uruchomienie

1. Zainstaluj plik Skydive-WireGuard-unsigned.ipa z Actions przy użyciu tego samego identyfikatora aplikacji i zespołu podpisującego. Zachowaj rozszerzenie Live Activity. Włącz profil Skydive w WireGuard. Jeśli parowanie wygasło, użyj Settings → Phone control.
2. Na ekranie głównym wybierz **Zadanie z planu ChatGPT**. Przycisk **Start session** nadal otwiera usługę Skydive.
3. Wybierz **Continue with ChatGPT**, właściwe konto i przestrzeń roboczą. Zezwól na użycie planu, jeśli chcesz go udostępnić. Nowe logowanie ma osobny wpis w pęku kluczy.
4. Wybierz model obsługujący obrazy. Opcjonalny **Test tekstowy bez zrzutu ekranu** wysyła krótkie zapytanie do tego modelu. Test potwierdza dostęp do tekstu, nie do obrazów ani sterowania.
5. Otwórz wcześniej Kalkulator i ustaw widoczny wynik. Wróć do trybu zadań, wybierz **Tylko odczyt**, wpisz lub podyktuj „Jaką liczbę widzisz?” i rozpocznij zadanie. Po potwierdzeniu poczekaj na komunikat **Otwórz aplikację**, przełącz się do Kalkulatora i zostaw ekran nieruchomo. Po kilku sekundach wróć, aby przeczytać odpowiedź. Powrót przerywa trwające zadanie.
6. Jeśli odczyt działa, wypróbuj **1 ruch** z poleceniem „Stuknij cyfrę 7” w Kalkulatorze. Przy sterowaniu obserwuj ekran. iOS może skrócić czas w tle.

## Zakres i prywatność

- Przez maksymalnie 25 s w tle agent może wysłać do OpenAI polecenie i do trzech zrzutów całego ekranu, w tym widoczne powiadomienia. Pierwszy zrzut jest wykonywany po co najmniej 4 s w tle. W trybie odczytu wysyłany jest jeden obraz. Tryb zadań nie wysyła dźwięku. Dyktowanie na klawiaturze działa na zasadach iOS.
- Poza odczytem dostępne są stuknięcia, przewijanie i wpisywanie dosłownych fragmentów polecenia w aktywne pole (do 32 drukowalnych znaków ASCII). Telefon powinien być ustawiony pionowo. Aplikację docelową otwierasz sam. Nie ma ciągłej rozmowy głosowej.
- Model może się pomylić. Nie otwieraj prywatnych danych, haseł, płatności ani ekranów z nieodwracalnymi działaniami. Nie zmieniaj aplikacji w trakcie sterowania. Powrót do Skydive zatrzymuje kolejne ruchy.
- Test i zadania mogą zużywać plan lub kredyty zgodnie z ustawieniami ChatGPT. [Sprawdź użycie](https://chatgpt.com/settings/usage). Dostęp i naliczanie zależą od OpenAI, wybranego modelu oraz zasad przestrzeni roboczej. Wskaźniki widoczne w historii Skydive nie określają dostępności tego trybu.
- Jeśli zespół nie pozwala na użycie planu w aplikacjach zewnętrznych, administrator może sprawdzić ustawienia dostępu. Przy błędzie logowania lub wyczerpaniu limitu aplikacja przerywa zadanie. Nie przełącza się na inną usługę.
- Dane konta i sesji trybu zadań przechowywane są w lokalnym pęku kluczy. Wylogowanie usuwa tokeny tego trybu i próbuje unieważnić sesję. Identyfikator instalacji oraz informacje pozwalające ponownie wybrać konto zostają zachowane.

[Dokumentacja integracji OpenAI](https://developers.openai.com/siwc/token-sharing-open-source) · [Ograniczenia](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations)
