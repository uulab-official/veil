import Foundation

/// Whether Veil's menus show the tools for checking and reviewing Veil itself: running an app check,
/// checking the daily-use apps, and preparing a review evidence folder.
///
/// They write diagnostics files and are meant for whoever is testing Veil, so a person using Windows apps
/// does not see them in the Veil and menu bar menus. Turn them on with
/// `defaults write <Veil's bundle identifier> showDeveloperTools -bool YES` and reopen the menu.
/// The setup panel keeps its own app check button, which the first-run steps ask for.
enum DeveloperToolsPreference {
    static let showKey = "showDeveloperTools"
    static let showByDefault = false
}
