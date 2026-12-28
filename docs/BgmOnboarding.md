# BgmOnboarding

`BgmOnboarding` implements the non-dismissible, three-page first-launch onboarding sheet.

## Dependencies

- `BgmCore` (uses `URLRewriteCenter` for outgoing catalog and icon requests)
- `BgmLogger`
- Foundation / UIKit / ImageIO

`BgmOnboarding` does not depend on `BgmSourceModule`. The App target injects the module installation closure backed by `SourceUpdateClient` and `SourceModuleStore`.

## Public API

- `BgmOnboarding.version` — module version string.
- `OnboardingPreferences` — `UserDefaults`-backed persistence using key `"BgmOnboarding.hasCompletedOnboarding"` (defaults to `false`). Provides `hasCompletedOnboarding`, `markCompleted()`, and `reset()`.
- `PresetModuleChannel` — `.stable` (`"稳定版"`) and `.beta` (`"测试版"`).
- `PresetModuleItem` — one entry from `preset_list.json` (`name`, `package`, `versionName`, `versionCode`, `compatible`, `description`, `icon`, `download`). Provides `resolvedDownloadURL` and `resolvedIconURL`, substituting `${versionName}`, `${versionCode}`, and `${package}` placeholders (and upgrading icon `http` URLs to `https`).
- `PresetModuleCatalog` — `{ stable: [PresetModuleItem], beta: [PresetModuleItem] }`.
- `InstalledPresetModuleInfo` / `InstalledPresetModulesProvider` / `PresetModuleInstallState` — compares local installed `versionCode` against remote entries (`.notInstalled`, `.updateAvailable`, `.upToDate`). Up-to-date modules are disabled and excluded from individual selection and "全选"; older installed versions remain selectable for upgrade with a `"可更新"` badge.
- `PresetModuleError` — typed network/decoding/URL resolution errors with Chinese `errorDescription`.
- `PresetModuleClient` — fetches `preset_list.json` (default: `https://raw.githubusercontent.com/MSTAT-Lseng/bgm_downloader_modules/master/preset_list.json`) through `URLRewriteCenter.rewrite(_:)`.
- `OnboardingViewController` — three-page paged sheet controller:
  1. Welcome (`welcome_smile.png`) — app overview cards (calendar, favorites, search sources).
  2. Network Proxy (`welcome_proxy.png`) — proxy notice cards.
  3. Recommended Modules (`welcome_modules.png`) — selectable `stable` and `beta` list with a select-all toggle across selectable items in both groups, refresh/retry, skip, and a modal installation progress popup (`OnboardingInstallProgressViewController`).
- `PresetModulesViewController` — standalone dismissible `.pageSheet` presenting only page 3 (no horizontal scroll view or pages 1–2), launched from the Sources tab's `+` menu ("安装推荐模块"). Both `OnboardingViewController` and `PresetModulesViewController` share the App target's signature-verifying installer (`SourceUpdateClient.downloadAndInstall(from:expectedPackageName:in:)`).

## Resources

Welcome illustrations live under `Modules/BgmOnboarding/Sources/BgmOnboarding/Resources/`:

- `welcome_smile.png`
- `welcome_proxy.png`
- `welcome_modules.png`

Because SPM `.process("Resources")` copies loose PNGs into the resource bundle, `OnboardingResources.image(named:)` falls back to `Bundle.module.url(forResource:withExtension:)` + `UIImage(contentsOfFile:)`.

## Presentation & Persistence Behavior

- Presented by `MainTabBarController.ensureOnboardingPresentedIfNeeded()` as a `.large()` `.pageSheet` with `isModalInPresentation = true`, `prefersGrabberVisible = false`, and no close button.
- Checked in both `MainTabBarController.viewDidAppear(_:)` and `SceneDelegate.sceneDidBecomeActive(_:)` so switching to the background or relaunching before completion keeps the sheet enforced.
- `OnboardingPreferences.markCompleted()` is called only when the user taps "跳过" on page 3 or finishes from the installation progress popup.
- Launch-time automatic app update checking is deferred until onboarding completes so it does not compete with the onboarding sheet.


## Launch recommendation checks

`OnboardingPreferences` records the initial recommended catalog and remembers modules declined in later launch prompts. `RecommendedModuleLaunchChecker` fetches only newly published modules that are not installed.
