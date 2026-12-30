"""Prepare a private, already-synced Scribe stage; never build, sign or publish."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import stat
from tempfile import NamedTemporaryFile
from zipfile import BadZipFile, ZipFile, ZIP_STORED

ROOT = Path(__file__).resolve().parents[2]
PINS = Path("entry/src/main/cpp/packs.inc")
CATALOG = Path("entry/src/main/ets/core/MarketCatalog.ets")
RAW = "resources/rawfile/model.sjmodel"
NOTICES = "resources/rawfile/notices.txt"
PROFILE = "build-profile.json5"
OWNER = ".scribe-feature"
CANDIDATES = {"small", "parakeet-v2", "sensevoice"}
LIMIT = 4_000_000_000  # Conservative decimal GB; measure finished archives, not sources.


def require(ok, message):
    if not ok:
        raise ValueError(message)


def regular_path(path):
    # Do not follow directory junctions, symlinks, or other Windows redirects.
    for item in (path, *path.parents):
        try:
            info = item.lstat()
        except FileNotFoundError:
            continue
        require(not stat.S_ISLNK(info.st_mode) and not (
            getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT
        ), f"Redirected path: {item}")
    return path


def pins():
    result = {}
    for line in (ROOT / PINS).read_text("ascii").splitlines():
        if not line.startswith("//"):
            match = re.fullmatch(r'\{"([a-z0-9-]+)","([a-f0-9]{64})",\{(.+)\}\},', line)
            require(match, "Malformed packs.inc")
            kind, sha, entries = match.groups()
            sizes = re.findall(r'\{"[^"\n]+",(\d+)\}', entries)
            require(kind not in result and sizes, "Duplicate or empty model pin")
            result[kind] = (sum(map(int, sizes)), sha)
    return result


def name(kind):
    return "m_" + kind.replace("-", "")


def dump(obj):
    return json.dumps(obj, indent=2, ensure_ascii=False) + "\n"


def replace(path, text):
    regular_path(path)
    if path.exists() and path.read_text("utf-8") == text:
        return
    temp = NamedTemporaryFile(dir=path.parent, delete=False)
    tmp = Path(temp.name)
    try:
        with temp:
            temp.write(text.encode("utf-8"))
        tmp.replace(path)
    finally:
        tmp.unlink(missing_ok=True)


def check_file(path, pin):
    require(regular_path(path).stat().st_size == pin[0], f"Wrong size: {path.name}")
    with path.open("rb") as stream:
        require(hashlib.file_digest(stream, "sha256").hexdigest() == pin[1],
                f"Wrong SHA-256: {path.name}")


def feature(stage, kind, pin):
    module = name(kind)
    folder = regular_path(stage / module)
    marker = regular_path(folder / OWNER)
    if not folder.exists():
        folder.mkdir()
        marker.write_text(kind, encoding="ascii")
    require(marker.read_text("ascii") == kind, f"Unmanaged module: {module}")
    raw = regular_path(folder / "src/main" / RAW)
    raw.parent.mkdir(parents=True, exist_ok=True)
    if not raw.exists():
        with NamedTemporaryFile(dir=folder, delete=False) as temp:
            tmp = Path(temp.name)
        try:
            shutil.copyfile(ROOT / "dist/models" / (kind + ".sjmodel"), tmp)
            check_file(tmp, pin)
            tmp.replace(raw)
        finally:
            tmp.unlink(missing_ok=True)
    else:
        check_file(raw, pin)
    credits = regular_path(raw.parent / "notices.txt")
    replace(credits, (ROOT / "entry/src/main" / NOTICES).read_text("utf-8"))
    require(set(raw.parent.iterdir()) == {raw, credits}, f"Unexpected raw files: {module}")
    replace(folder / "src/main/module.json5", dump({"module": {
        "name": module, "type": "feature", "deviceTypes": ["tablet"],
        "deliveryWithInstall": False, "installationFree": False
    }}))
    replace(folder / PROFILE, dump({"apiType": "stageMode", "targets": [{"name": "default"}]}))
    replace(folder / "oh-package.json5", dump({"name": module, "version": "1.0.0", "dependencies": {}}))
    replace(folder / "hvigorfile.ts", (ROOT / "entry/hvigorfile.ts").read_text("utf-8"))


def registration(kind):
    return {"name": name(kind), "srcPath": "./" + name(kind),
            "targets": [{"name": "default", "applyToProducts": ["default"]}]}


def prepare(stage, kinds, models, candidate):
    profile = regular_path(stage / PROFILE)
    catalog = regular_path(stage / CATALOG)
    require(catalog.parent.is_dir(), "Missing synced entry core")
    if catalog.exists():
        require(re.fullmatch(r'export const marketKinds: string\[\] = \[[a-z0-9", -]*\];?',
                             catalog.read_text("utf-8-sig").strip()), "Unmanaged MarketCatalog")
    config = json.loads(profile.read_text("utf-8-sig"))
    app = config["app"]
    entries = config["modules"]
    require(entries[0] == json.loads((ROOT / PROFILE).read_text("utf-8"))["modules"][0],
            "Unexpected entry registration")
    for item in entries[1:]:
        require(any(item == registration(k) and
                    regular_path(stage / name(k) / OWNER).read_text("ascii") == k
                    for k in models if k != "base"), "Unmanaged module registration")
    if candidate:
        require(not app.get("signingConfigs") and not any(
            "signingConfig" in product for product in app["products"]
        ), "Candidate requires a separate unsigned stage")
        require(any(mode["name"] == "release" for mode in app["buildModeSet"]),
                "Use a fresh candidate stage, not a debug stage")
    else:
        app["buildModeSet"] = [m for m in app["buildModeSet"] if m["name"] == "debug"]
        require(len(app["buildModeSet"]) == 1, "Missing debug mode")
    for kind in kinds:
        check_file(ROOT / "dist/models" / (kind + ".sjmodel"), models[kind])
    for kind in kinds:
        feature(stage, kind, models[kind])
    config["modules"] = entries[:1] + [registration(k) for k in kinds]
    replace(profile, dump(config))
    replace(catalog, "export const marketKinds: string[] = " + json.dumps(kinds) + ";\n")


def verify(app, kinds, models, release=False):
    expected = {name(k): k for k in kinds} | {"entry": "base"}
    require(app.stat().st_size <= LIMIT, "APP exceeds 4 GB")
    with ZipFile(app) as bundle:
        for part in bundle.infolist():
            if not part.filename.endswith(".hap"):
                continue
            require(part.file_size <= LIMIT, "HAP exceeds 4 GB")
            with bundle.open(part) as stream, ZipFile(stream) as hap:
                meta = json.loads(hap.read("module.json"))
                module = meta["module"]
                app_info = json.loads((ROOT / "AppScope/app.json5").read_text("utf-8"))["app"]
                require(all(meta["app"][key] == app_info[key] for key in ("bundleName", "versionName", "versionCode")),
                        "Bundle or version mismatch")
                require(not release or not meta["app"].get("debug", False), "Debug module in release")
                require(not module.get("requestPermissions"), "Unexpected permissions")
                require(not any(p.lower().endswith((".p12", ".p7b", ".cer", ".pem", ".key", ".onnx", ".onnx_data", "norms.bin"))
                                for p in hap.namelist()), "Unexpected credential or weight")
                require(hap.read(NOTICES) == (ROOT / "entry/src/main" / NOTICES).read_bytes(), "Missing notices")
                if module["name"] == "entry":
                    abc = hap.read("ets/modules.abc")
                    require(not any(s in abc for s in (b"FILE_ACCESS_PERSIST", b"persistPermission", b"activatePermission", b"ScribeUI0")),
                            "Unexpected permission API or test harness")
                kind = expected.pop(module["name"])
                entry = kind == "base"
                require(module["type"] == ("entry" if entry else "feature") and
                        module["deliveryWithInstall"] is entry, "Incorrect delivery: " + kind)
                raw = "resources/rawfile/base.sjmodel" if entry else RAW
                require([p for p in hap.namelist() if p.endswith(".sjmodel")] == [raw],
                        "Missing or unexpected model: " + kind)
                info = hap.getinfo(raw)
                size, digest = models[kind]
                require(info.compress_type == ZIP_STORED and info.file_size == size,
                        "Compressed or wrong length: " + kind)
                with hap.open(info) as data:
                    require(hashlib.file_digest(data, "sha256").hexdigest() == digest,
                            "Bad model digest: " + kind)
                print(module["name"], part.file_size, "bytes, STORED and SHA-256 OK")
    require(not expected, "Missing HAP: " + ", ".join(expected))


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("stage", type=Path)
    parser.add_argument("--models", nargs="+", required=True)
    parser.add_argument("--release-candidate", action="store_true", help="Unsigned candidate stage only")
    parser.add_argument("--ack-licenses", action="store_true", help="Confirm license review for candidate")
    parser.add_argument("--verify-app", type=Path, help="Read-only check of a built APP")
    args = parser.parse_args()
    try:
        models = pins()
        kinds = args.models
        require(set(kinds) <= models.keys() - {"base"}, "Unknown or built-in model")
        require(len(set(map(name, kinds))) == len(kinds), "Duplicate module")
        require(args.release_candidate == args.ack_licenses,
                "Candidate requires both --release-candidate and --ack-licenses")
        if args.release_candidate:
            require(set(kinds) <= CANDIDATES, "Model outside reviewed candidate set")
        stage = regular_path(args.stage.absolute()).resolve(strict=True)
        require((stage != ROOT and ROOT not in stage.parents and stage not in ROOT.parents) or
                (ROOT / ".cache/store-modules") in stage.parents, "Not an isolated stage")
        marker = regular_path(stage / ".scribe-stage").read_bytes()
        try:
            owner = marker.decode("utf-8-sig")
        except UnicodeDecodeError:
            owner = marker.decode("mbcs")  # Windows PowerShell 5.1 Set-Content
        require(Path(owner.strip()) == ROOT, "Wrong stage owner")
        for path in (PINS, Path("AppScope/app.json5"), Path("entry/src/main/module.json5")):
            require(regular_path(stage / path).read_bytes() == (ROOT / path).read_bytes(),
                    "Stale stage: sync first")
        if args.verify_app:
            verify(args.verify_app, kinds, models, args.release_candidate)
        else:
            prepare(stage, kinds, models, args.release_candidate)
            print("Unsigned candidate" if args.release_candidate else "Private debug",
                  "stage prepared:", *map(name, kinds))
    except (OSError, ValueError, TypeError, KeyError, IndexError, BadZipFile) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
