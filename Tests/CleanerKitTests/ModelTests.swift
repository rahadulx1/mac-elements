import Foundation
import CleanerKit

func modelTests() {
    test("categories") {
        expectEqual(CategoryID.allCases.count, 10)
        let titles = CategoryID.allCases.map(\.title)
        expect(titles.allSatisfy { !$0.isEmpty })
        expectEqual(Set(titles).count, titles.count)
        expectEqual(CategoryID.allCases.filter(\.needsFullDiskAccess), [.mail])
    }
    test("locateTool") {
        var env = CleanerEnvironment.live()
        env.toolSearchPaths = ["/nope", "/bin"]
        expectEqual(locateTool("sh", in: env), "/bin/sh")
        expectEqual(locateTool("definitely-not-a-tool", in: env), nil)
    }
    test("liveEnvironmentExpandsHome") {
        let env = CleanerEnvironment.live()
        expect(env.toolSearchPaths.contains(env.home.path + "/.cargo/bin"))
        expect(!env.toolSearchPaths.contains { $0.hasPrefix("~") })
    }
    test("itemID") {
        let a = CleanItem(category: .logs, title: "x", paths: [URL(fileURLWithPath: "/a/b")], action: .deleteContents)
        expectEqual(a.id, "logs:/a/b")
        let b = CleanItem(category: .developer, title: "x", action: .command(tool: "brew", args: ["cleanup", "-s"]))
        expectEqual(b.id, "developer:brew cleanup -s")
        let c = CleanItem(category: .snapshots, title: "x", action: .deleteSnapshot(date: "2026-01-01-000000"))
        expectEqual(c.id, "snapshots:2026-01-01-000000")
    }
    test("fakeHomeAndRunner") {
        let h = FakeHome(); defer { h.cleanup() }
        let f = h.file("a/b.bin", bytes: 10)
        expect(FileManager.default.fileExists(atPath: f.path))
        h.runner.set("/bin/echo hi", stdout: "hi\n")
        expectEqual(h.runner.run("/bin/echo", ["hi"]).stdout, "hi\n")
        expectEqual(h.runner.calls, ["/bin/echo hi"])
    }
    test("processRunner") {
        let r = ProcessRunner(timeout: 5, extraPath: [])
        let o = r.run("/bin/echo", ["hello"])
        expectEqual(o.status, 0); expectEqual(o.stdout, "hello\n")
        expectEqual(r.run("/bin/sh", ["-c", "exit 3"]).status, 3)
        expectEqual(r.run("/nonexistent/tool", []).status, -1)
        // large output must not deadlock the pipe
        let big = r.run("/bin/sh", ["-c", "head -c 500000 /dev/zero | tr '\\0' x"])
        expectEqual(big.stdout.count, 500000)
        let slow = ProcessRunner(timeout: 0.5, extraPath: []).run("/bin/sleep", ["10"])
        expectEqual(slow.status, -1)
    }
}
