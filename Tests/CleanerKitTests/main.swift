import Foundation

modelTests()
pathRulesTests()
catalogTests()
ownershipTests()
leftoverTests()
toolItemsTests()
deleterTests()

if failures > 0 {
    print("FAILED: \(failures) failure(s)")
    exit(1)
}
print("All tests passed")
