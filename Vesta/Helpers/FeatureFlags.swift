import Foundation

/// Central registry for feature flags.
///
/// Flags are hardcoded for now. The implementation can later be backed by
/// Firebase Remote Config, paid-plan entitlements, or A/B assignment without
/// touching call sites.
enum FeatureFlags {
    /// AI-assisted recipe generation (RecipeGenerationView + API key config).
    /// Not production-ready; hidden from the UI.
    ///
    /// In DEBUG builds it can be re-enabled for development via UserDefaults,
    /// e.g. launch argument `-feature.aiRecipeGeneration YES` or
    /// `defaults write com.app.Vesta feature.aiRecipeGeneration -bool YES`.
    static var aiRecipeGeneration: Bool {
        #if DEBUG
            UserDefaults.standard.bool(forKey: "feature.aiRecipeGeneration")
        #else
            false
        #endif
    }
}
