//
//  PromptloApp.swift
//  Promptlo
//
//  Created by Nicolas Rosales on 6/10/25.
//

import SwiftUI
import AppKit

@main
struct PromptloApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var settingsManager = SettingsManager.shared

    var body: some Scene {
        WindowGroup {
            MainView()
                .environmentObject(settingsManager)
                .frame(minWidth: 760, minHeight: 520)
        }
        Settings {
            SettingsView()
                .environmentObject(settingsManager)
                .frame(minWidth: 460, minHeight: 300)
        }
    }
}

