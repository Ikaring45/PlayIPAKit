extension UIKitGuest {
    // A fresh guest has never requested authorization. No system prompts,
    // notification delivery, or host permission state are exposed.
    static let guestNotificationSettings = [
        "authorizationStatus":0, // UNAuthorizationStatusNotDetermined
        "alertStyle":0, // UNAlertStyleNone
        "showPreviewsSetting":2, // UNShowPreviewsSettingNever
        "providesAppNotificationSettings":0,
        // UNNotificationSettingNotSupported for unavailable delivery features.
        "soundSetting":0, "badgeSetting":0, "alertSetting":0,
        "notificationCenterSetting":0, "lockScreenSetting":0, "carPlaySetting":0,
        "criticalAlertSetting":0, "announcementSetting":0, "timeSensitiveSetting":0,
        "scheduledDeliverySetting":0, "directMessagesSetting":0
    ]

    func notificationSettingsCall(_ selector:String,_ object:Int,_ kind:String,_ arg:Int) throws -> Bool {
        if kind == "UNUserNotificationCenter", selector == "getNotificationSettingsWithCompletionHandler:" {
            guard object != 0, object == notificationCenter, arg != 0 else {
                throw Stop("通知設定の取得先または完了処理が不正です")
            }
            let settings = try make("UNNotificationSettings")
            try enqueueCallback(arg,argument:settings)
            return true
        }
        guard kind == "UNNotificationSettings", let value = Self.guestNotificationSettings[selector],
              objects[object] == kind else { return false }
        cpu.x[0] = value
        return true
    }
}
