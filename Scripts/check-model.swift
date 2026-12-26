import Foundation
@main struct Check {
    static func main() async throws {
        let engine = LocalEngine(file:URL(fileURLWithPath:CommandLine.arguments[1]))
        let result = try await engine.choose("Alarm",labels:["Zegar światowy","Alarm","Stoper"])
        print("Alarm label (expected index 1):",result as Any)
        guard result == 1 else { throw GlideError("Unexpected label") }
        let semantic = try await engine.choose("Chcę zmienić jasność ekranu",labels:["Bluetooth","Ekran i jasność","Bateria"])
        print("Brightness label (expected index 1):",semantic as Any)
        let answer = try await engine.answer("Ile to dwa plus dwa?",labels:[])
        print("Local answer:",answer)
        await engine.unload()
    }
}
