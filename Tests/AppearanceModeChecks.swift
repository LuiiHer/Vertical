import Foundation

@main
enum AppearanceModeChecks {
    static func main() {
        precondition(AppearanceMode.allCases == [.system, .light, .softWhite, .dark, .pureBlack, .scheduled])
        precondition(!AppearanceMode.system.isPureSurface)
        precondition(!AppearanceMode.light.isPureSurface)
        precondition(AppearanceMode.softWhite.isPureSurface)
        precondition(!AppearanceMode.dark.isPureSurface)
        precondition(AppearanceMode.pureBlack.isPureSurface)
        precondition(!AppearanceMode.scheduled.isPureSurface)

        precondition(AppearanceMode.light.resolvedIsDark == false)
        precondition(AppearanceMode.softWhite.resolvedIsDark == false)
        precondition(AppearanceMode.dark.resolvedIsDark == true)
        precondition(AppearanceMode.pureBlack.resolvedIsDark == true)
        precondition(AppearanceMode.system.resolvedIsDark == nil)
        precondition(AppearanceMode.scheduled.resolvedIsDark == nil)

        precondition(AppearanceMode(rawValue: "softWhite") == .softWhite)
        precondition(AppearanceMode(rawValue: "pureBlack") == .pureBlack)
        precondition(AppearanceMode(rawValue: "invalid") == nil)

        let schedule = AppearanceSchedule.standard
        precondition(schedule.light == 7 * 60 && schedule.dark == 19 * 60)
        precondition(AppearanceSchedule(light: 420, dark: 420) == nil)
        print("AppearanceMode checks: PASS")
    }
}
