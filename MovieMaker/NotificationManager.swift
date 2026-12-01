//
//  NotificationManager.swift
//  QuickMovie
//
//  Handles local notifications for video completion
//

import Foundation
import UserNotifications

class NotificationManager {
    static let shared = NotificationManager()

    private init() {}

    func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            if granted {
                print("✅ Notification permission granted")
            } else if let error = error {
                print("❌ Notification permission error: \(error)")
            }
        }
    }

    func sendVideoCompleteNotification() {
        let content = UNMutableNotificationContent()
        content.title = NSLocalizedString("Video Compilation Ready!", comment: "Push notification title when export completes")
        content.body = NSLocalizedString("Your video has been saved to Photos", comment: "Push notification body")
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil // Send immediately
        )

        UNUserNotificationCenter.current().add(request) { error in
            if let error = error {
                print("❌ Failed to send notification: \(error)")
            } else {
                print("✅ Notification sent")
            }
        }
    }

    /// Rendered but not saved yet (free export used, no Pro): invite them back to watch it.
    func sendReelReadyNotification() {
        let content = UNMutableNotificationContent()
        content.title = NSLocalizedString("Your reel is ready!", comment: "Push notification title when a reel is rendered but not yet saved")
        content.body = NSLocalizedString("Open Movie Maker to watch it and save it.", comment: "Push notification body when a reel is rendered but not yet saved")
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil // Send immediately
        )

        UNUserNotificationCenter.current().add(request) { error in
            if let error = error {
                print("❌ Failed to send notification: \(error)")
            }
        }
    }
}
