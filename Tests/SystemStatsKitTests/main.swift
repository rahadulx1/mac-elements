import Foundation

formatTests()
mathTests()
networkTests()
smcTests()
bluetoothBatteryTests()
claudeUsageTests()
liveSamplerTests()

if failures > 0 {
    print("FAILED: \(failures) failure(s)")
    exit(1)
}
print("All tests passed")
