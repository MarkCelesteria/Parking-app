"""Build a self-contained download page from a verified, published release."""
import hashlib
import html
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import urllib.request

REPO = "MarkCelesteria/Parking-app"
BASE = f"https://github.com/{REPO}/releases"
SIGNER = "c607ce5fd2a318c509856d0511ae0ee8a30ceec751398280a966d94032bd27b6"
ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build"
OUT = BUILD / "pages"


def latest():
    headers = {"User-Agent": "ParkIT-Pages", "Accept": "application/vnd.github+json"}
    if token := os.getenv("GH_TOKEN"):
        headers["Authorization"] = "Bearer " + token
    req = urllib.request.Request(f"https://api.github.com/repos/{REPO}/releases/latest",
                                 headers=headers)
    with urllib.request.urlopen(req, timeout=35) as response:
        data = json.load(response)
    tag = data["tag_name"]
    if data["draft"] or data["prerelease"] or not re.fullmatch(r"v\d+\.\d+\.\d+", tag):
        raise ValueError("A published stable version is required")
    return data


def asset(release, name):
    # Only public release URLs are eligible. No API token is sent to the CDN.
    tag = release["tag_name"]
    url = f"{BASE}/download/{tag}/{name}"
    entry, = [a for a in release["assets"] if a["name"] == name]
    if (entry["browser_download_url"] != url or entry["state"] != "uploaded"
            or not 0 < entry["size"] < 300 * 1024**2):
        raise ValueError(f"Invalid download for {name}")
    directory = BUILD / "page-downloads" / tag
    directory.mkdir(parents=True, exist_ok=True)
    target = directory / name
    if not target.exists() or target.stat().st_size != entry["size"]:
        with urllib.request.urlopen(url, timeout=120) as src, target.open("wb") as dest:
            shutil.copyfileobj(src, dest)
    digest = hashlib.sha256()
    with target.open("rb") as source:
        for block in iter(lambda: source.read(1024**2), b""):
            digest.update(block)
    if (entry["digest"] != "sha256:" + digest.hexdigest()
            or target.stat().st_size != entry["size"]):
        raise ValueError(f"Integrity check failed for {name}")
    print(f"Checked {name} {digest.hexdigest()}")
    return target, url, f"{entry['size']/1e6:.1f} MB", digest.hexdigest()


def verify_apk(apk):
    sdk = Path(os.environ.get("ANDROID_HOME") or os.environ["ANDROID_SDK_ROOT"])
    tool = "apksigner.bat" if os.name == "nt" else "apksigner"
    tools = sdk / "build-tools"
    signer = tools / "36.0.0" / tool
    if not signer.is_file():
        signer = sorted(tools.glob("*/" + tool))[-1]
    print(f"Using {signer}")
    certs = subprocess.check_output(
        [str(signer), "verify", "--print-certs", str(apk)], text=True)
    fingerprints = re.findall(
        r"^Signer #\d+ certificate SHA-256 digest: ([0-9a-f]{64})$",
        certs, flags=re.MULTILINE | re.IGNORECASE)
    if [x.lower() for x in fingerprints] != [SIGNER]:
        print([line for line in certs.splitlines() if "SHA-256" in line])
        raise ValueError("Unexpected Android signing certificate")


def build():
    release = latest()
    tag = release["tag_name"]
    apk, android_url, android_size, android_hash = asset(release, f"ParkIT-{tag[1:]}.apk")
    verify_apk(apk)
    options, hashes = [], []
    for abi, label in [("arm64-v8a", "ARM 64-bit"), ("armeabi-v7a", "ARM 32-bit"),
                       ("x86_64", "Intel / AMD 64-bit")]:
        name = f"ParkIT-{tag[1:]}-{abi}.apk"
        if not any(entry["name"] == name for entry in release["assets"]):
            continue
        apk, url, size, digest = asset(release, name)
        verify_apk(apk)
        options.append(f'<li><a data-abi="{abi}" data-size="{size}" href="{html.escape(url)}">'
                       f'{label} · {size}</a></li>')
        hashes.append(f'<label>{label} · SHA-256</label><code>{digest}</code>')
    values = dict(TAG=tag, RELEASE=f"{BASE}/tag/{tag}", DATE=release["published_at"][:10],
                  ANDROID=android_url, APK_SIZE=android_size,
                  APK_HASH=android_hash, SIGNER=SIGNER)
    OUT.mkdir(parents=True, exist_ok=True)
    source = ROOT / "site"
    template = (source / "index.html").read_text(encoding="utf8")
    result = re.sub(r"{{([A-Z_]+)}}", lambda m: html.escape(values[m.group(1)]), template)
    result = result.replace("<!-- packages -->", "".join(options))
    result = result.replace("<!-- hashes -->", "".join(hashes))
    if options:
        result = result.replace('id="packages" hidden', 'id="packages"')
        result = result.replace('class="package-link" hidden', 'class="package-link"')
    (OUT / "index.html").write_text(result, encoding="utf8")
    for f in ("style.css", "preview.js", "parking.svg"):
        shutil.copyfile(source / f, OUT / f)
    shutil.copyfile(ROOT / "android/app/src/main/res/mipmap-xxxhdpi/parkit_logo.png",
                    OUT / "parkit.png")
    print(f"Published files ready for {tag}")


if __name__ == "__main__":
    build()
