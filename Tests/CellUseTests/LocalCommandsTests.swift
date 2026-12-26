import XCTest
@testable import CellUse

final class LocalCommandsTests: XCTestCase {
    func testPolish() {
        XCTAssertEqual(LocalCommand.parse("Otwórz zegara potem kliknij Alarm."),[.shortcut(.clock),.tap("alarm")])
        XCTAssertEqual(LocalCommand.parse("Otwórz Zegar, a potem kliknij Alarm."),[.shortcut(.clock),.tap("alarm")])
        XCTAssertEqual(LocalCommand.parse("Przewiń w dół i przeczytaj ekran"),[.shortcut(.down),.read])
        XCTAssertEqual(LocalCommand.parse("Wybierz opcję zmiany jasności"),[.choose("zmiany jasności")])
        XCTAssertEqual(LocalCommand.parse("Otwórz Ustawienia"),[.launch("ustawienia")])
        XCTAssertEqual(LocalCommand.parse("Co znaczy kliknij Alarm?"),[.ask("Co znaczy kliknij Alarm?")])
        XCTAssertFalse(LocalCommand.read.needsControl)
        XCTAssertTrue(LocalCommand.tap("alarm").needsControl)
        XCTAssertEqual(LocalCommand.parse("Otwórz Zegar potem stop"),[])
        XCTAssertEqual(LocalCommand.parse("Otwórz Zegar potem nieznane polecenie"),[])
        XCTAssertEqual(LocalCommand.parse("Pytanie\nkliknij Alarm"),[])
    }

    func testModelGrounding() {
        let items = ["Bluetooth","Ekran i jasność","Bateria"]
        XCTAssertEqual(LocalMatch.evaluate("Chcę zmienić jasność ekranu",labels:items),.backed(1))
        XCTAssertEqual(LocalMatch.evaluate("zmiany jasności",labels:items),.backed(1))
        XCTAssertEqual(LocalMatch.evaluate("poziom naładowania",labels:items),.unknown)
        XCTAssertEqual(LocalMatch.evaluate("opcje",labels:items),.unknown)
        XCTAssertEqual(LocalMatch.evaluate("zmiana jasności",labels:["Ekran i jasność","Poziom jasności"]),.ambiguous)
        XCTAssertEqual(LocalMatch.evaluate("nieznany ekran hasła prywatnego",labels:items),.unknown)
    }

    func testSafety() {
        for label in ["Kup teraz","Zapłać","Usuń","Send","Wyślij SMS","Zezwól","Sign in","Zadzwoń","Zatwierdź","Delete account"] {
            XCTAssertTrue(ScreenLabel.sensitive(label),label)
        }
        let settingsRow = ScreenLabel(text:"Face ID i kod",x:0.4,y:0.7)
        XCTAssertFalse(settingsRow.tappable)
        XCTAssertFalse(ScreenLabel.privateScreen([settingsRow]))
        XCTAssertTrue(ScreenLabel.privateScreen([.init(text:"Face ID",x:0.4,y:0.7)]))
        let alarm = ScreenLabel(text:"Alarm",x:0.45,y:0.90)
        XCTAssertEqual(alarm.verified(in:[alarm]),alarm)
        XCTAssertNil(alarm.verified(in:[alarm,alarm]))
        XCTAssertNil(alarm.verified(in:[.init(text:"Alarm",x:0.49,y:0.50)]))
        XCTAssertNil(alarm.verified(in:[alarm,.init(text:"Hasło",x:0.3,y:0.4)]))
        XCTAssertEqual(ScreenLabel.key("Dźwięki i Łączność"),"dzwieki i lacznosc")
        var turn = LiveTurn()
        let first = turn.begin(control:true)
        XCTAssertTrue(turn.reserve(first))
        let second = turn.begin(control:false)
        XCTAssertFalse(turn.reserve(first))
        XCTAssertFalse(turn.reserve(second))
    }
}
