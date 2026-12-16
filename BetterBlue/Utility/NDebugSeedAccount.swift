//
//  NDebugSeedAccount.swift
//  N Link
//
//  Debug builds launched with `-NSeedFakeAccount` get a fake account
//  with one Ioniq 5 N when the store has no accounts, so layouts can be
//  checked in the simulator without signing in. Release builds: no-op.
//

import BetterBlueKit
import SwiftData
import SwiftUI

struct NDebugSeedAccount: ViewModifier {
    @Environment(\.modelContext) private var modelContext

    func body(content: Content) -> some View {
        #if DEBUG
        content.task {
            guard ProcessInfo.processInfo.arguments.contains("-NSeedFakeAccount"),
                  (try? modelContext.fetchCount(FetchDescriptor<BBAccount>())) == 0
            else { return }
            seed()
        }
        #else
        content
        #endif
    }

    #if DEBUG
    private func seed() {
        let account = BBAccount(
            username: "testaccount@betterblue.com", password: "betterblue",
            refreshToken: "", pin: "1234", brand: .fake, region: .canada
        )
        modelContext.insert(account)

        let vehicle = BBVehicle(from: Vehicle(
            vin: "FAKE-IONIQ5N-001", regId: "REG001", model: "IONIQ 5N",
            accountId: account.id, fuelType: .electric, generation: 3,
            odometer: Distance(length: 31168, units: .kilometers)
        ))
        vehicle.lockStatus = .locked
        vehicle.climateStatus = VehicleStatus.ClimateStatus(
            defrostOn: false, airControlOn: false, steeringWheelHeatingOn: false,
            temperature: Temperature(value: 22, units: .celsius)
        )
        vehicle.evStatus = VehicleStatus.EVStatus(
            charging: false, chargeSpeed: 0,
            evRange: VehicleStatus.FuelRange(range: Distance(length: 222, units: .kilometers), percentage: 80),
            plugType: .unplugged, chargeTime: .seconds(0)
        )
        vehicle.battery12V = 90
        vehicle.doorOpen = VehicleStatus.DoorStatus(frontLeft: false, frontRight: false, backLeft: false, backRight: false)
        vehicle.trunkOpen = false
        vehicle.hoodOpen = false
        vehicle.lastUpdated = Date()
        vehicle.syncDate = Date()
        modelContext.insert(vehicle)
        account.vehicles?.append(vehicle)
        try? modelContext.save()
    }
    #endif
}
