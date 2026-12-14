import Foundation

hidppPacketTests()
effectEncoderTests()
presetStoreTests()
controlLogicTests()
buttonMappingTests()

if failures > 0 {
    print("FAILED: \(failures) failure(s)")
    exit(1)
}
print("All tests passed")
