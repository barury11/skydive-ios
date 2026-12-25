import Foundation
import XCTest
@testable import CellUse

final class PlanProtocolTests: XCTestCase {
    func testWaitsForTerminalEvent() throws {
        var stream = PlanStream()
        XCTAssertNil(try stream.receive("event: response.output_text.delta"))
        XCTAssertNil(try stream.receive(#"data: {"type":"response.output_text.delta","delta":"OK"}"#))
        XCTAssertEqual(try stream.receive(#"data: {"type":"response.completed"}"#), "OK")
        var finalOnly = PlanStream()
        XCTAssertEqual(try finalOnly.receive(#"data: {"type":"response.completed","response":{"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"done"}]}]}}"#), "done")
    }

    func testLimitAfterPartialOutputNeverDeliversAction() throws {
        var stream = PlanStream()
        XCTAssertNil(try stream.receive(#"data: {"type":"response.output_text.delta","delta":"tap"}"#))
        XCTAssertThrowsError(try stream.receive(#"data: {"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}}"#)) {
            XCTAssertEqual($0 as? PlanStream.Failure, .limit)
        }
        XCTAssertEqual(PlanStream.failure(Data(),status:403), .unavailable)
        XCTAssertEqual(PlanStream.failure(Data(),status:401), .authorization)
        XCTAssertThrowsError(try stream.receive("data: [DONE]"))
    }

    func testScreenControlsAreBounded() throws {
        func checked(_ json: String, _ input: Bool = true) throws -> PhoneAction {
            try JSONDecoder().decode(PlanStep.self,from:Data(json.utf8)).checked(goal:"Wpisz kot",allowInput:input)
        }
        let tap = #"{"action":"tap","x":0.5,"y":0.4,"message":"ok"}"#
        XCTAssertEqual(try checked(tap),.tap(x:0.5,y:0.4))
        XCTAssertThrowsError(try checked(tap,false))
        XCTAssertThrowsError(try checked(#"{"action":"tap","x":-1,"y":0.4,"message":"ok"}"#))
        XCTAssertThrowsError(try checked(#"{"action":"type","text":"spoof","message":"ok"}"#))
        XCTAssertThrowsError(try checked(#"{"action":"type","text":"kot\n","message":"ok"}"#))
        XCTAssertEqual(try checked(#"{"action":"type","text":"kot","message":"ok"}"#),.typeText("kot"))
        XCTAssertEqual(try checked(#"{"action":"finish","message":"ok"}"#,false),.finish)
        XCTAssertThrowsError(try checked(#"{"action":"send","message":"ok"}"#))
    }
}
