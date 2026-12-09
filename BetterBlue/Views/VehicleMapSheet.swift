//
//  VehicleMapSheet.swift
//  车辆位置：整页地图。
//
//  The vehicle page is not built on a map any more, so the map lives
//  here: the selected vehicle's marker, centered, with the same
//  pan/zoom and recenter behavior the map layer had.
//

import BetterBlueKit
import MapKit
import SwiftUI

struct VehicleMapSheet: View {
    let vehicle: BBVehicle
    @State private var mapRegion: MKCoordinateRegion
    @State private var recentering = MapRecentering()

    init(vehicle: BBVehicle) {
        self.vehicle = vehicle
        let center = vehicle.coordinate
            ?? CLLocationCoordinate2D(latitude: 31.2304, longitude: 121.4737)
        _mapRegion = State(initialValue: MKCoordinateRegion(
            center: center,
            span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
        ))
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            SimpleMapView(
                currentVehicle: vehicle,
                mapRegion: $mapRegion,
                recentering: recentering
            )
            .ignoresSafeArea(edges: .bottom)

            if recentering.isOffCenter {
                RecenterButton(recentering: recentering, isCovered: .constant(false))
                    .padding(.trailing, DSSpacing.lg)
                    .padding(.bottom, DSSpacing.xl)
            }
        }
        .navigationTitle("车辆位置")
        .navigationBarTitleDisplayMode(.inline)
    }
}
