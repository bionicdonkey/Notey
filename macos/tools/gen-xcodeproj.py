#!/usr/bin/env python3
"""Regenerates Notey.xcodeproj and its shared scheme. Run from anywhere:

    python3 macos/tools/gen-xcodeproj.py

The generated files are committed. Source files are never listed in the project: each target
owns a folder (a folder-synchronized group), so adding a file to the folder adds it to the target.
The version comes from the Linux app's Cargo.toml, so the two apps cannot drift apart.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from xcodeproj_lib import build, oid  # noqa: E402

PROJECT = "Notey"
APP = "Notey"
HERE = os.path.dirname(os.path.abspath(__file__))


def crate_version():
    # The one deliberate read outside macos/ (check-separation allows Cargo.toml for this).
    text = open(os.path.join(HERE, "..", "..", "Cargo.toml")).read()
    return re.search(r'^version\s*=\s*"([^"]+)"', text, re.M).group(1)


SPEC = {
    "name": PROJECT,
    "packages": [{"path": "Packages/NoteyCore", "products": ["NoteyCore"]}],
    "project_settings": {
        "SDKROOT": "macosx",
        "MACOSX_DEPLOYMENT_TARGET": "14.0",
        "SWIFT_VERSION": "5.0",
        # Universal: one build that runs on Intel and Apple silicon.
        "ARCHS": "arm64 x86_64",
        "ONLY_ACTIVE_ARCH": "NO",
        "CODE_SIGN_STYLE": "Manual",
        "CODE_SIGN_IDENTITY": "-",
        "CLANG_ENABLE_MODULES": "YES",
        "ENABLE_USER_SCRIPT_SANDBOXING": "NO",
        "ENABLE_HARDENED_RUNTIME": "YES",
        # Previews add an unsigned __preview.dylib that breaks ad-hoc signing of a universal build.
        # The debug dylib stays: the unit tests run in xctest and find the app's code in it.
        "ENABLE_PREVIEWS": "NO",
        "MARKETING_VERSION": crate_version(),
        "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
        "CURRENT_PROJECT_VERSION": "1",
    },
    "project_settings_debug": {
        "ONLY_ACTIVE_ARCH": "YES",
        "ENABLE_TESTABILITY": "YES",
        "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG",
    },
    "targets": [
        {
            "name": "Notey", "kind": "app", "folders": ["App"], "product_name": APP,
            "products": ["NoteyCore"],
            "settings": {
                "PRODUCT_BUNDLE_IDENTIFIER": "casa.alera.Notey",
                "PRODUCT_NAME": APP,
                "PRODUCT_MODULE_NAME": "Notey",
                "GENERATE_INFOPLIST_FILE": "YES",
                "INFOPLIST_FILE": "Config/Notey-Info.plist",
                "INFOPLIST_KEY_CFBundleDisplayName": APP,
                "INFOPLIST_KEY_NSPrincipalClass": "NSApplication",
                "INFOPLIST_KEY_LSMinimumSystemVersion": "14.0",
                "INFOPLIST_KEY_LSApplicationCategoryType": "public.app-category.developer-tools",
                "INFOPLIST_KEY_NSHumanReadableCopyright": "GPL-3.0-or-later",
                "ENABLE_APP_SANDBOX": "NO",
            },
        },
        {
            "name": "NoteyUnitTests", "kind": "unit", "folders": ["Tests/UnitTests"],
            "depends": ["Notey"], "products": ["NoteyCore"],
            "settings": {
                "PRODUCT_BUNDLE_IDENTIFIER": "casa.alera.Notey.unit",
                "PRODUCT_NAME": "NoteyUnitTests",
                "GENERATE_INFOPLIST_FILE": "YES",
                "BUNDLE_LOADER": "$(TEST_HOST)",
                "TEST_HOST": "$(BUILT_PRODUCTS_DIR)/%s.app/Contents/MacOS/%s" % (APP, APP),
            },
        },
    ],
}


def ref(target, built):
    return (
        '<BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "%s" '
        'BuildableName = "%s" BlueprintName = "%s" ReferencedContainer = "container:%s.xcodeproj">'
        "</BuildableReference>" % (oid("target" + target), built, target, PROJECT)
    )


def scheme():
    app = ref("Notey", APP + ".app")
    unit = ref("NoteyUnitTests", "NoteyUnitTests.xctest")
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "1600" version = "1.7">
  <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
    <BuildActionEntries>
      <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">{app}</BuildActionEntry>
    </BuildActionEntries>
  </BuildAction>
  <TestAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv = "YES">
    <Testables>
      <TestableReference skipped = "NO">{unit}</TestableReference>
    </Testables>
  </TestAction>
  <LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" debugServiceExtension = "internal" allowLocationSimulation = "YES">
    <BuildableProductRunnable runnableDebuggingMode = "0">{app}</BuildableProductRunnable>
  </LaunchAction>
  <ProfileAction buildConfiguration = "Release" shouldUseLaunchSchemeArgsEnv = "YES" savedToolIdentifier = "" useCustomWorkingDirectory = "NO" debugDocumentVersioning = "YES"></ProfileAction>
  <AnalyzeAction buildConfiguration = "Debug"></AnalyzeAction>
  <ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES"></ArchiveAction>
</Scheme>
"""


if __name__ == "__main__":
    root = os.path.join(HERE, "..")
    dest = os.path.join(root, PROJECT + ".xcodeproj")
    os.makedirs(os.path.join(dest, "xcshareddata", "xcschemes"), exist_ok=True)
    open(os.path.join(dest, "project.pbxproj"), "w").write(build(SPEC))
    open(os.path.join(dest, "xcshareddata", "xcschemes", PROJECT + ".xcscheme"), "w").write(scheme())
    print("wrote", dest)
