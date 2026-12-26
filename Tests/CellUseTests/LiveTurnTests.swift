import XCTest
@testable import CellUse

final class LiveTurnTests: XCTestCase {
    func testReadOnlyNeverReservesAnAction() {
        var turn = LiveTurn()
        let key = turn.begin(control:false)
        XCTAssertTrue(turn.accepts(key))
        XCTAssertFalse(turn.reserve(key))
        XCTAssertNil(LiveShortcut.parse("Otwórz Zegar",control:false))
        XCTAssertEqual(LiveShortcut.parse("Stop!",control:false),.stop)
        XCTAssertEqual(LiveShortcut.parse("Pauza.",control:false),.pause)
    }

    func testCorrectionAndStopFenceOldCompletions() {
        var turn = LiveTurn()
        let first = turn.begin(control:true)
        let second = turn.begin(control:true)
        XCTAssertFalse(turn.reserve(first))
        XCTAssertTrue(turn.reserve(second))
        for _ in 1..<LiveTurn.actionCeiling { XCTAssertTrue(turn.reserve(second)) }
        XCTAssertFalse(turn.reserve(second))
        turn.invalidate()
        XCTAssertFalse(turn.accepts(second))
        let third = turn.begin(control:true)
        XCTAssertFalse(turn.reserve(second))
        XCTAssertEqual(turn.remaining,LiveTurn.actionCeiling)
        XCTAssertTrue(turn.reserve(third))
    }

    func testOnlyExactShortcuts() {
        XCTAssertNil(LiveShortcut.parse("Nie otwieraj Spotify",control:true))
        XCTAssertNil(LiveShortcut.parse("Powiedz stop",control:true))
        XCTAssertEqual(LiveShortcut.parse(" OTWÓRZ MAPY! ",control:true),.maps)
        XCTAssertEqual(LiveShortcut.parse("Anuluj",control:false),.cancel)
        XCTAssertEqual(LiveShortcut.parse("Uruchom Spotify!",control:true),.spotify)
        XCTAssertNil(LiveShortcut.parse("Uruchom Spotify i wyszukaj",control:true))
        for word in ["Przewiń w dół","Przewiń w górę","swipe left","swipe right"] {
            let action = LiveShortcut.parse(word,control:true)?.swipe
            XCTAssertNotNil(action)
            XCTAssertNil(action?.inputValidationError)
            XCTAssertNil(LiveShortcut.parse(word,control:false))
        }
    }

    private let blank = [UInt8](repeating:80,count:LiveScreen.count)
    private let tap = PhoneAction.tap(x:0.5,y:0.5)

    private func block(_ x: Range<Int>, _ y: Range<Int>) -> [UInt8] {
        var image = blank
        for j in y { for i in x { image[j*LiveScreen.width+i] = 220 } }
        return image
    }

    func testAnimationAwayFromTargetIsAllowedWithoutLosingWatchSensitivity() {
        let card = block(2..<17,8..<24)
        XCTAssertTrue(LiveScreen.changedForObservation(blank,card))
        XCTAssertTrue(LiveScreen.unchanged(blank,card,action:tap))
        XCTAssertFalse(LiveScreen.unchanged(blank,card,action:.tap(x:0.2,y:0.2)))
        XCTAssertFalse(LiveScreen.unchanged(blank,card,action:.typeText("hi")))
        let status = block(0..<36,0..<3)
        XCTAssertTrue(LiveScreen.unchanged(blank,status,action:tap))
        XCTAssertFalse(LiveScreen.changedForObservation(blank,status))
        let single = block(18..<19,36..<37)
        XCTAssertTrue(LiveScreen.unchanged(blank,single,action:tap))
        let banner = block(0..<36,4..<10)
        XCTAssertTrue(LiveScreen.unchanged(blank,banner,action:tap))
        XCTAssertFalse(LiveScreen.unchanged(blank,banner,action:.tap(x:0.5,y:0.09)))
    }

    func testStaleProposalUsesNewDecisionWithoutSpendingOrReplayingInput() {
        var turn = LiveTurn()
        let key = turn.begin(control:true)
        let moved = block(17..<20,36..<37)
        XCTAssertEqual(turn.review(key,action:tap,proposed:blank,latest:moved,age:1),.refresh)
        XCTAssertEqual(turn.remaining,LiveTurn.actionCeiling)
        let newTarget = PhoneAction.tap(x:0.22,y:0.24)
        XCTAssertEqual(turn.review(key,action:newTarget,proposed:moved,latest:moved,age:1),.deliver)
        XCTAssertTrue(turn.reserve(key))
        XCTAssertEqual(turn.review(key,action:tap,proposed:blank,latest:moved,age:1),.refresh)
        XCTAssertEqual(turn.review(key,action:tap,proposed:blank,latest:moved,age:1),.stop)
        XCTAssertEqual(turn.remaining,LiveTurn.actionCeiling-1)
        let other = turn.begin(control:true)
        XCTAssertEqual(turn.refreshes,0)
        XCTAssertEqual(turn.review(key,action:tap,proposed:blank,latest:blank,age:1),.stop)
        XCTAssertEqual(turn.review(other,action:tap,proposed:blank,latest:moved,age:1),.refresh)
    }

    func testReadOnlyWatchAndInvalidFramesNeverControlThePhone() {
        var turn = LiveTurn()
        let readOnly = turn.begin(control:false)
        XCTAssertEqual(turn.review(readOnly,action:tap,proposed:blank,latest:blank,age:1),.stop)
        let watch = turn.begin(control:true,watching:true)
        XCTAssertEqual(turn.review(watch,action:tap,proposed:blank,latest:blank,age:1),.stop)
        XCTAssertFalse(turn.reserve(watch))
        let key = turn.begin(control:true)
        XCTAssertEqual(turn.review(key,action:tap,proposed:[],latest:[],age:1),.stop)
        XCTAssertEqual(turn.review(key,action:tap,proposed:blank,latest:blank,age:.nan),.stop)
        XCTAssertEqual(turn.review(key,action:.tap(x:.nan,y:0.5),proposed:blank,latest:blank,age:1),.stop)
        turn.invalidate()
        XCTAssertEqual(turn.review(key,action:tap,proposed:blank,latest:blank,age:1),.stop)
    }

    func testSlowReasoningAndLargeTransitions() {
        var turn = LiveTurn()
        let key = turn.begin(control:true)
        let clock = block(2..<5,1..<3)
        XCTAssertEqual(turn.review(key,action:tap,proposed:blank,latest:clock,age:15),.deliver)
        XCTAssertEqual(turn.review(key,action:.typeText("ok"),proposed:blank,latest:blank,age:15),.refresh)
        XCTAssertEqual(turn.review(key,action:tap,proposed:blank,latest:blank,age:31),.refresh)
        XCTAssertFalse(LiveScreen.unchanged(blank,block(0..<36,22..<56),action:tap))
        var list = blank
        for row in stride(from:7,to:68,by:6) {
            for col in 2..<14 { list[row*36+col] = 180 }
        }
        XCTAssertFalse(LiveScreen.unchanged(blank,list,action:tap))
        XCTAssertTrue(LiveScreen.sameGesture(tap,.tap(x:0.507,y:0.506)))
        XCTAssertFalse(LiveScreen.sameGesture(tap,.tap(x:0.60,y:0.50)))
    }

    func testEffortOnlyOnRecognizedModels() {
        XCTAssertTrue(PlanStream.canUseLowEffort("gpt-6.2-sol"))
        XCTAssertFalse(PlanStream.canUseLowEffort("unknown"))
        XCTAssertFalse(PlanStream.canUseLowEffort("gpt-6.2-sol-custom"))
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
