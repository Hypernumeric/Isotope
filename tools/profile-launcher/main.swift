import Foundation

// Build-time only. Both the embedded and packaged launcher consume this output.
func generate() throws {
    let args = CommandLine.arguments
    guard args.count == 4 else { throw GameProfilesError.invalid(["expected template, profiles, destination"]) }
    let template = try String(contentsOfFile: args[1], encoding: .utf8)
    let pieces = template.components(separatedBy: "\n# ISOTOPE_PROFILE_ROWS\n")
    guard pieces.count == 2 else { throw GameProfilesError.invalid(["expected exactly one profile marker"]) }
    let rows = try GameProfileRouting.compile(Data(contentsOf: URL(fileURLWithPath: args[2])))
    try (pieces[0] + "\n" + rows + "\n" + pieces[1]).write(toFile: args[3], atomically: true, encoding: .utf8)
}

do {
    try generate()
} catch {
    FileHandle.standardError.write(Data("profile-launcher: \(error)\n".utf8))
    exit(1)
}
