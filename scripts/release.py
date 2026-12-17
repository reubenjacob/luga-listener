"""Sign a macOS archive and its GitHub Releases feed. Does not publish."""
import os
import plistlib
import subprocess
import zipfile
from xml.etree import ElementTree as xml

from sparkle import bundle, install, releases, root

secret = os.environ.pop("SPARKLE_PRIVATE_KEY", "")
if os.getenv("CI") and not secret:
    raise SystemExit("Configure SPARKLE_PRIVATE_KEY before releasing")
signer = install() / "bin/sign_update"
key = ["--ed-key-file", "-"] if secret else ["--account", "com.lugalabs.listener"]


def sign(*args):
    return subprocess.check_output([signer, *key, *args], text=True,
                                   input=secret or None).strip()


with zipfile.ZipFile(bundle) as z:
    info = plistlib.loads(z.read("Luga Listener.app/Contents/Info.plist"))
version = info["CFBundleShortVersionString"]
tag = f"v{version}"
if os.getenv("GITHUB_REF_NAME", tag) != tag:
    raise SystemExit(f"Release tag must match {tag}")
url = f"https://github.com/reubenjacob/luga-listener/releases/download/{tag}/{bundle.name}"
signature = sign("-p", bundle)
sign("--verify", bundle, signature)
subprocess.run(["swift", root / "scripts/verify.swift", bundle,
                info["SUPublicEDKey"], signature], check=True)
rss = xml.Element("rss", {"version": "2.0",
                          "xmlns:sparkle": "http://www.andymatuschak.org/xml-namespaces/sparkle"})
channel = xml.SubElement(rss, "channel")
xml.SubElement(channel, "title").text = "Luga Listener"
item = xml.SubElement(channel, "item")
xml.SubElement(item, "title").text = f"Luga Listener {version}"
xml.SubElement(item, "sparkle:version").text = info["CFBundleVersion"]
xml.SubElement(item, "sparkle:shortVersionString").text = version
xml.SubElement(item, "sparkle:minimumSystemVersion").text = info["LSMinimumSystemVersion"]
xml.SubElement(item, "enclosure", {"url": url, "type": "application/octet-stream",
                                  "length": str(bundle.stat().st_size),
                                  "sparkle:edSignature": signature})
feed = releases / "appcast.xml"
xml.indent(rss)
xml.ElementTree(rss).write(feed, encoding="utf-8", xml_declaration=True)
sign(feed)
sign("--verify", feed)
print("Verified", tag, bundle, feed)
