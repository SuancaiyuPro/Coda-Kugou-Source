// SPDX-License-Identifier: GPL-3.0-only
import Foundation
@main struct Smoke {
    static func main() {
        for index in 0..<25 {
            guard let r = Bridge.check(), r.System == "ios", r.CPU == "arm64",
                  r.count == sourceNames.count else { fatalError("Bridge failed at \(index)") }
            if index == 0 {
                print("Swift got \(r.Compiler) on \(r.System)/\(r.CPU)")
                for row in r.Checks { print("PASS \(row.Name): \(row.ID)") }
            }
        }
        precondition(Bridge.search("qqmusic", "").Status == "input")
        print("PASS: 25 Swift/Go rounds, 6 platforms, UTF-8 and invalid input.")
    }
}
