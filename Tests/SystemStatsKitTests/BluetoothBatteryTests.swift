import Foundation
import SystemStatsKit

func bluetoothBatteryTests() {
    test("batteryText") {
        expectEqual(BluetoothBattery(main: 99).text, "99%")
        expectEqual(BluetoothBattery(left: 80, right: 75, caseLevel: 40).text, "L 80% R 75%")
        expectEqual(BluetoothBattery(left: 80, right: 80).text, "80%")
        expectEqual(BluetoothBattery(right: 60).text, "R 60%")
        expectEqual(BluetoothBattery(caseLevel: 40).text, "Case 40%")
        expectEqual(BluetoothBattery().text, nil)
        expectEqual(BluetoothBattery(left: 80, right: 15).lowest, 15)
    }
    test("normalizeAddress") {
        expectEqual(BluetoothBattery.normalize(address: "D0:C0:50:B9:DB:91"), "d0-c0-50-b9-db-91")
        expectEqual(BluetoothBattery.normalize(address: "d0-c0-50-b9-db-91"), "d0-c0-50-b9-db-91")
    }
    test("parseSystemProfiler") {
        let json = """
        {"SPBluetoothDataType":[{"controller_properties":{},
          "device_connected":[
            {"Buds":{"device_address":"AA:BB:CC:DD:EE:01","device_batteryLevelLeft":"80%",
                     "device_batteryLevelRight":"75%","device_batteryLevelCase":"40%"}},
            {"Mouse":{"device_address":"AA:BB:CC:DD:EE:02","device_minorType":"Mouse"}}],
          "device_not_connected":[
            {"Keyboard":{"device_address":"AA:BB:CC:DD:EE:03","device_batteryLevelMain":"55%"}}]}]}
        """
        let r = BluetoothBattery.parseSystemProfiler(Data(json.utf8))
        expectEqual(r["aa-bb-cc-dd-ee-01"], BluetoothBattery(left: 80, right: 75, caseLevel: 40))
        expectEqual(r["aa-bb-cc-dd-ee-03"], BluetoothBattery(main: 55))
        expectEqual(r["aa-bb-cc-dd-ee-02"], nil)
        expectEqual(BluetoothBattery.parseSystemProfiler(Data("x".utf8)), [:])
    }
}
