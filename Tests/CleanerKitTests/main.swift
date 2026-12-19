import Foundation

modelTests()
pathRulesTests()
catalogTests()
ownershipTests()
leftoverTests()
removedAppsTests()
toolItemsTests()
deleterTests()
extraCategoryTests()
devCategoryTests()
internalTests()
fileToolsTests()

if failures > 0 {
    print("FAILED: \(failures) failure(s)")
    exit(1)
}
print("All tests passed")
