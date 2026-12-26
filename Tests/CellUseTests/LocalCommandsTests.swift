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

    func testSafety() {
        for label in ["Kup teraz","Zapłać","Usuń","Send","Wyślij SMS","Zezwól","Sign in","Zadzwoń","Zatwierdź","Delete account"] {
            XCTAssertTrue(ScreenLabel.sensitive(label),label)
        }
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
