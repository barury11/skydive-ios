"""Use explicit Swift 6.3 syntax in temporary copies. Preserve iOS 27 and device behavior."""
from pathlib import Path
import sys

def adapt(path: Path) -> None:
    if ".build" not in path.resolve().parts:
        raise ValueError("This adapter only operates inside .build")
    if path.name == "Package.swift":
        replacements = [
            ("// swift-tools-version: 6.4", "// swift-tools-version: 6.3"),
            (".iOS(.v27),", '.iOS("27.0"),'),
        ]
    elif path.name == "NativeSessionLifecycle.swift":
        replacements = [
            ("throws(NativeSessionFailure) -> Void = { _ in",
             "throws(NativeSessionFailure) -> Void = { _ async throws(NativeSessionFailure) in"),
        ]
    elif path.name == "DeviceHubNativeSessionClient.swift":
        # Swift 6.3 does not consistently infer typed throws on a closure.
        replacements = []
        for args, call in [
            ("request", "factory.makePairingSession"),
            ("request", "factory.makeRemoteSession"),
            ("request", "factory.verifyRemotePairing"),
            ("command", "executor.send"),
            ("requestID, outcome", "executor.completePersistence"),
            ("", "executor.start"),
            ("", "executor.cancel"),
        ]:
            head = "{ " + args + " in" if args else "{"
            tail = "\n" + (" " * (12 if "," in args else 16)) + "try await " + call + "("
            explicit = "{ " + (args or "()") + " async throws(NativeSessionFailure) in"
            replacements.append((head + tail, explicit + tail))
    elif path.name == "build-protocol-xcframework.sh":
        replacements = [
            (r"'^Xcode 27(\.|$)'", r"'^Xcode 26[.]6([.]|$)'"),
            ("Device Hub requires Xcode 27", "This compatibility build requires Xcode 26.6"),
        ]
    else:
        raise ValueError("Unexpected build input")
    content = path.read_text()
    for before, after in replacements:
        if content.count(before) != 1:
            raise ValueError(f"{path.name}: pinned build metadata changed")
        content = content.replace(before, after)
    path.write_text(content)

if __name__ == "__main__":
    adapt(Path(sys.argv[1]))
