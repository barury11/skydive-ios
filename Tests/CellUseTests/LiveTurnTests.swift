import XCTest
@testable import CellUse

final class LiveTurnTests: XCTestCase {
    func testReadOnlyNeverReservesAnAction() {
        var turn = LiveTurn()
        let key = turn.begin(limit:0)
        XCTAssertTrue(turn.accepts(key))
        XCTAssertFalse(turn.reserve(key))
        XCTAssertNil(LiveShortcut.parse("Otwórz Zegar",control:false))
        XCTAssertEqual(LiveShortcut.parse("Stop!",control:false),.stop)
        XCTAssertEqual(LiveShortcut.parse("Pauza.",control:false),.pause)
    }

    func testCorrectionAndStopFenceOldCompletions() {
        var turn = LiveTurn()
        let first = turn.begin(limit:5)
        let second = turn.begin(limit:1)
        XCTAssertFalse(turn.reserve(first))
        XCTAssertTrue(turn.reserve(second))
        XCTAssertFalse(turn.reserve(second))
        turn.invalidate()
        XCTAssertFalse(turn.accepts(second))
        let third = turn.begin(limit:100)
        XCTAssertFalse(turn.reserve(second))
        XCTAssertEqual(turn.remaining,12)
        XCTAssertTrue(turn.reserve(third))
    }

    func testOnlyExactShortcuts() {
        XCTAssertNil(LiveShortcut.parse("Nie otwieraj Spotify",control:true))
        XCTAssertNil(LiveShortcut.parse("Powiedz stop",control:true))
        XCTAssertEqual(LiveShortcut.parse(" OTWÓRZ MAPY! ",control:true),.maps)
        XCTAssertEqual(LiveShortcut.parse("Anuluj",control:false),.cancel)
        for word in ["Przewiń w dół","Przewiń w górę","swipe left","swipe right"] {
            let action = LiveShortcut.parse(word,control:true)?.swipe
            XCTAssertNotNil(action)
            XCTAssertNil(action?.inputValidationError)
            XCTAssertNil(LiveShortcut.parse(word,control:false))
        }
    }

    func testStaleScreenAndSmallTargetChange() {
        let frame = [UInt8](repeating:0,count:36*72)
        var next = frame
        XCTAssertFalse(LiveScreen.unchanged([],[]))
        next[15] = 255
        XCTAssertTrue(LiveScreen.unchanged(frame,next))
        for i in 17...19 { next[36*36+i] = 100 }
        XCTAssertFalse(LiveScreen.unchanged(frame,next,action:.tap(x:0.5,y:0.5)))
        XCTAssertTrue(LiveScreen.unchanged(frame,next,action:.tap(x:0.2,y:0.2)))
        for i in 120...240 { next[i] = 100 }
        XCTAssertFalse(LiveScreen.unchanged(frame,next))
    }
    func testReplyFenceAndActionPolicy() throws {
        let one = #"{"action":"swipe_left","message":"Dalej"}"#
        let step = try PlanStep.decodeReply("```json\n" + one + "\n```")
        XCTAssertThrowsError(try step.checked(goal:"test",allowInput:false,horizontal:true))
        XCTAssertThrowsError(try step.checked(goal:"test",allowInput:true))
        XCTAssertEqual(try step.checked(goal:"test",allowInput:true,horizontal:true),LiveShortcut.left.swipe)
        XCTAssertThrowsError(try PlanStep.decodeReply(one+one))
        XCTAssertThrowsError(try PlanStep.decodeReply("```json\n" + one))
        XCTAssertThrowsError(try PlanStep.decodeReply(#"{"action":"finish","message":"  "}"#))
    }
}
