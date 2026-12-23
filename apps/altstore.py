import datetime, json, pathlib, sys

version, notes, size = sys.argv[1], sys.argv[2], int(sys.argv[3])
path = pathlib.Path(__file__).with_name("altstore.json")
repo = "https://github.com/Febsho/AIOBooks-Server"
raw = "https://raw.githubusercontent.com/Febsho/AIOBooks-Server/main/apps"
versions = json.loads(path.read_text())["apps"][0]["versions"] if path.exists() else []
entry = {"version": version, "date": datetime.date.today().isoformat(), "localizedDescription": notes,
         "downloadURL": f"{repo}/releases/download/apps-v{version}/AIOBooks-iOS.ipa", "size": size,
         "minOSVersion": "26.0"}
path.write_text(json.dumps({
    "name": "AIOBooks", "identifier": "me.febsho.aiobooks.source",
    "apps": [{
        "name": "AIOBooks", "bundleIdentifier": "me.febsho.aiobooks", "developerName": "Febsho",
        "localizedDescription": "Audiobooks, books, comics and manga from your AIOBooks server.",
        "iconURL": f"{raw}/ios/App/Assets.xcassets/AppIcon.appiconset/Icon.png",
        "versions": [entry] + [v for v in versions if v["version"] != version],
        "appPermissions": {"entitlements": [], "privacy": {
            "NSPhotoLibraryAddUsageDescription": "Save comic and manga panels to your photo library."}},
    }],
    "news": [],
}, indent=2) + "\n")
