// swift-tools-version: 5.9
import PackageDescription
import AppleProductTypes

let package = Package(
    name: "KesedarNative",
    defaultLocalization: "tr",
    platforms: [.iOS(.v17)],
    products: [.iOSApplication(name: "KesedarNative", targets: ["App"],
        bundleIdentifier: "local.kesedar.portfolio.swiftpm", teamIdentifier: "",
        displayVersion: "0.1", bundleVersion: "1",
        appIcon: .asset("AppIcon"), accentColor: .presetColor(.green),
        supportedDeviceFamilies: [.phone, .pad],
        supportedInterfaceOrientations: [.portrait],
        additionalInfoPlistContentFilePath: "BackupTypes.plist")],
    targets: [.executableTarget(name: "App", path: ".", exclude: ["README.md", "BackupTypes.plist", "KesedarWidgetExtension", "NativeWidgetProject"], resources: [.copy("Artwork"), .process("Assets.xcassets"), .copy("LocalizationCatalog.json"), .copy("PrivacyInfo.xcprivacy"), .process("Localizable.xcstrings")])]
)
