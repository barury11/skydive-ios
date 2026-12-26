import Foundation
@main struct Check {
    static func main() async throws {
        let engine = LocalEngine(file:URL(fileURLWithPath:CommandLine.arguments[1]))
        let result = try await engine.choose("Alarm",labels:["Zegar światowy","Alarm","Stoper"])
        let semantic = try await engine.choose("Chcę zmienić jasność ekranu",labels:["Bluetooth","Ekran i jasność","Bateria"])
        let suggestion = try await engine.choose("Gdzie sprawdzę poziom naładowania?",labels:["Bluetooth","Ekran i jasność","Bateria"])
        let answer = try await engine.answer("Ile to dwa plus dwa?",labels:[])
        let line = """
        Alarm label (expected index 1): \(String(describing:result?.index))
        Brightness label (expected index 1): \(String(describing:semantic?.index))
        Ungrounded suggestion (must not auto-tap): \(String(describing:suggestion))
        Local answer: \(answer)

        """
        FileHandle.standardOutput.write(Data(line.utf8))
        await engine.unload()
        guard result?.index == 1, semantic?.index == 1, suggestion?.automatic != true, !answer.isEmpty else { exit(1) }
    }
}
