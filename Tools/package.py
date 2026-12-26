"""Create a metadata-free ZIP with UTF-8 names and portable executable bits."""
from hashlib import sha256
from pathlib import Path
import plistlib
import stat
import subprocess
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

out = Path(__file__).resolve().parents[1] / "build"
app = out / "G HUB 修复.app"
subprocess.run(["codesign", "--verify", "--strict", "--deep", app], check=True)
meta = plistlib.loads((app / "Contents/Info.plist").read_bytes())
arch = subprocess.check_output(
    ["lipo", "-archs", app / "Contents/MacOS/GHubRepair"], text=True
).strip().replace(" ", "-")
version = meta["CFBundleShortVersionString"]
archive = out / f"GHub-Repair-{version}-macOS-{arch}.zip"
manifest = {
    "Contents/Info.plist",
    "Contents/Resources/Icon.icns",
    "Contents/_CodeSignature/CodeResources",
    "Contents/MacOS/GHubRepair",
}
with ZipFile(archive, "w", compression=ZIP_DEFLATED) as z:
    for path in sorted(manifest):
        src = app / path
        if src.is_symlink() or not src.is_file():
            raise ValueError(f"Invalid app resource {path}")
        info = ZipInfo(f"{app.name}/{path}")
        info.create_system = 3
        info.external_attr = (stat.S_IFREG | (src.stat().st_mode & 0o777)) << 16
        z.writestr(info, src.read_bytes(), compress_type=ZIP_DEFLATED)
checksum = f"{sha256(archive.read_bytes()).hexdigest()}  {archive.name}\n"
(out / "SHA256SUMS.txt").write_text(checksum)
print(checksum, end="")
