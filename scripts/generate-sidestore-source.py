"""Generate the SideStore source from the actual archived app, not guessed metadata."""
import datetime
import json
import os
import pathlib
import plistlib
import zipfile

version = os.environ["VERSION"]
asset = pathlib.Path(os.environ["ASSET"])
repo = os.environ["GITHUB_REPOSITORY"]
base = f"https://github.com/{repo}/releases"
tag_url = f"{base}/download/v{version}"
with zipfile.ZipFile(asset) as archive:
    app = plistlib.loads(archive.read("Payload/Waypoint.app/Info.plist"))
    assert app["CFBundleShortVersionString"] == version
    assert app["CFBundleIdentifier"] == "app.waypoint.ios"
    for name in archive.namelist():
        if name.startswith("Payload/Waypoint.app/PlugIns/") and name.endswith(".appex/Info.plist"):
            extension = plistlib.loads(archive.read(name))
            assert extension["CFBundleShortVersionString"] == version
            assert extension["CFBundleVersion"] == app["CFBundleVersion"]

source = {
    "name": "Waypoint",
    "identifier": "app.waypoint.ios.source",
    "sourceURL": f"{base}/latest/download/waypoint-source.json",
    "apps": [{
        "name": "Waypoint",
        "bundleIdentifier": app["CFBundleIdentifier"],
        "developerName": "Waypoint",
        "localizedDescription": "Waypoint: simulador de ubicación para desarrollo y pruebas en iOS.",
        "iconURL": f"{tag_url}/waypoint-icon.png",
        "versions": [{
            "version": version,
            "date": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z"),
            "downloadURL": f"{tag_url}/{asset.name}",
            "size": asset.stat().st_size,
            "minOSVersion": app.get("MinimumOSVersion", "17.4"),
            "localizedDescription": "Corrección del ciclo de vida de las rutas: la tarea pertenece al modelo de la aplicación y no se cancela automáticamente al desaparecer el planificador. La ejecución en segundo plano depende de iOS."
        }]
    }],
    "news": []
}
pathlib.Path("waypoint-source.json").write_text(json.dumps(source, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
