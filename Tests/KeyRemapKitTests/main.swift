import Foundation

hidTests()
ruleStoreTests()
keyCatalogTests()
ruleCompilerTests()

if failures > 0 {
    print("FAILED: \(failures) failure(s)")
    exit(1)
}
print("All tests passed")
