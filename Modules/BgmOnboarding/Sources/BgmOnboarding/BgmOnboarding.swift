// BgmOnboarding
// First-launch onboarding sheet, preferences, and recommended module catalog client.

import BgmLogger
import Foundation

public enum BgmOnboarding {
    public static let version = "1.0.0"

    static let logger = BgmLogger.module("BgmOnboarding")
}

#if canImport(UIKit)
import UIKit

enum OnboardingResources {
    static func image(named name: String) -> UIImage? {
        if let image = UIImage(named: name, in: .module, compatibleWith: nil) {
            return image
        }
        return Bundle.module
            .url(forResource: name, withExtension: "png")
            .flatMap { UIImage(contentsOfFile: $0.path) }
    }
}
#endif
