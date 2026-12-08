//
//  DigitalKeyView.swift
//  数字蓝牙钥匙（说明 + 官方配对入口说明）
//

import BetterBlueKit
import SwiftUI

struct DigitalKeyView: View {
    let vehicle: BBVehicle

    var body: some View {
        List {
            Section {
                LabeledContent("车辆", value: vehicle.displayName)
                LabeledContent("VIN", value: vehicle.vin)
            } header: {
                Text("数字蓝牙钥匙")
            }

            Section("注册蓝牙钥匙") {
                Text("蓝牙钥匙的安全认证由车辆与 Irdeto Keystone 安全模块完成，密钥保存在设备安全区。为保证车辆安全，注册与配对请使用官方 Kia App 完成；本应用不保存钥匙私钥。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("钥匙共享") {
                Text("钥匙共享同样由官方账号体系管理。可在官方 App 中邀请家人/好友共享数字钥匙；本应用可显示车辆状态与远程控制。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("数字蓝牙钥匙")
        .navigationBarTitleDisplayMode(.inline)
    }
}
