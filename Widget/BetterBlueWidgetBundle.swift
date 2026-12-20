//
//  BetterBlueWidgetBundle.swift
//  BetterBlueWidget
//
//  Created by Mark Schmidt on 8/29/25.
//

import AppIntents
import SwiftUI
import WidgetKit

@main
struct BetterBlueWidgetBundle: WidgetBundle {
    var body: some Widget {
        BetterBlueWidget()
        BetterBlueLockScreenWidget()
        BetterBlueLockScreenRangeWidget()
        K5LockScreenWidget()
        VehicleLockControlWidget()
        VehicleUnlockControlWidget()
        ClimateStartControlWidget()
        ClimateStopControlWidget()
        SurroundViewControlWidget()
        VehicleActivityWidget()
    }
}
