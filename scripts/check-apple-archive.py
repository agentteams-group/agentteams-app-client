"""Inspect the actual distribution layout, including the watch-only wrapper."""
import plistlib
import sys
from pathlib import Path


def read(path):
    with path.open("rb") as stream:
        return plistlib.load(stream)


def require(ok, message):
    if not ok:
        raise SystemExit(message)


archive, platform, bundle = sys.argv[1:]
app, = (Path(archive) / "Products/Applications").glob("*.app")
info = read(app / "Info.plist")
require(info["CFBundleIdentifier"] == bundle, "Unexpected root bundle ID")
require(info["DTPlatformName"] == "iphoneos", "Expected an iOS distribution archive")
if platform == "watch":
    require(info.get("ITSWatchOnlyContainer"), "Missing Watch-only stub")
    app, = (app / "Watch").glob("*.app")
    watch = read(app / "Info.plist")
    require(watch["CFBundleIdentifier"] == bundle + ".watchkitapp", "Unexpected watch ID")
    require(watch.get("WKWatchOnly") and watch.get("WKApplication"), "Missing Watch flags")
    for key in ("CFBundleVersion", "CFBundleShortVersionString"):
        require(info[key] == watch[key], "Mismatched " + key)
    info = watch
else:
    require(len(set(info["UISupportedInterfaceOrientations~ipad"])) == 4, "Missing iPad orientations")
    require(info["NSAppTransportSecurity"].get("NSAllowsLocalNetworking"), "Missing local network support")
require(not info.get("NSAppTransportSecurity", {}).get("NSAllowsArbitraryLoads"), "Unrestricted ATS")
require((app / info["CFBundleExecutable"]).is_file(), "Missing executable")
privacy = read(app / "PrivacyInfo.xcprivacy")
require(privacy.get("NSPrivacyTracking") is False, "Review tracking policy")
apis = {item["NSPrivacyAccessedAPIType"]: item["NSPrivacyAccessedAPITypeReasons"]
        for item in privacy["NSPrivacyAccessedAPITypes"]}
for category, reason in (("UserDefaults", "CA92.1"), ("FileTimestamp", "C617.1")):
    require(reason in apis.get("NSPrivacyAccessedAPICategory" + category, []), "Missing " + category)
print("Checked", archive, info["CFBundleIdentifier"], info["CFBundleShortVersionString"], info["CFBundleVersion"])
