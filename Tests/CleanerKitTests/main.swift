import Foundation

modelTests()
pathRulesTests()

if failures > 0 {
    print("FAILED: \(failures) failure(s)")
    exit(1)
}
print("All tests passed")
