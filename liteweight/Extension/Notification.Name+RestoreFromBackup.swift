import Foundation

let restoreFromBackupDataUserInfoKey = "restoreFromBackupData"
let importHevyCSVDataUserInfoKey = "importHevyCSVData"
let importHevyCSVErrorUserInfoKey = "importHevyCSVError"

extension Notification.Name {
    static let RestoreFromBackup = Notification.Name("RestoreFromBackup")
    static let ImportHevyCSV = Notification.Name("ImportHevyCSV")
}
