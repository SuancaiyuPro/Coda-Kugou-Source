"""Check one unsigned device package against its build diagnostics."""
import hashlib
import io
import plistlib
import re
import struct
import sys
import zipfile
from pathlib import Path, PurePosixPath

from history import scan

if not __debug__: raise RuntimeError("Assertions must be enabled")

def check_archive(f):
    names = f.namelist()
    assert f.testzip() is None
    assert len(names) == len(set(names))
    assert all(not PurePosixPath(n).is_absolute() and ".." not in PurePosixPath(n).parts for n in names)
    return names

def validate(data):
    with zipfile.ZipFile(io.BytesIO(data)) as ipa:
        names = check_archive(ipa)
        prefixes = [k[:-len("Info.plist")] for k in names if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", k)]
        assert len(prefixes) == 1
        prefix = prefixes[0]
        plist = plistlib.loads(ipa.read(prefix + "Info.plist"))
        assert plist["CFBundleIdentifier"] == "app.suancaiyupro.codamusiccore", plist["CFBundleIdentifier"]
        assert plist["CFBundleDisplayName"] == "Coda MC", plist.get("CFBundleDisplayName")
        assert plist["CFBundleShortVersionString"] == version
        assert plist["CFBundleVersion"] == build
        assert plist["MinimumOSVersion"] == "16.0", plist["MinimumOSVersion"]
        assert {1, 2} == set(plist["UIDeviceFamily"])
        assert not any(n.endswith(".mobileprovision") or n.endswith("CodeResources") for n in names)
        path = prefix + plist["CFBundleExecutable"]
        assert ipa.getinfo(path).external_attr >> 16 & 0o111
        for name in names:
            assert not name.lower().endswith((".key",".p12",".pem",".env",".sqlite",".mobileprovision"))
        for item in ["LICENSE","ThirdPartyNotices/MusicBot-Go-LICENSE.txt","PrivacyInfo.xcprivacy"]:
            assert len(ipa.read(prefix+item)) > 100
        assert b"go-taglib" in ipa.read(prefix+"ThirdPartyNotices/MusicBot-Go-LICENSE.txt")
        assert plistlib.loads(ipa.read(prefix+"PrivacyInfo.xcprivacy"))
        if plist.get("NSAppTransportSecurity",{}).get("NSAllowsArbitraryLoads"):
            print("::warning::Global ATS exception requires manual review")
        binary = ipa.read(path)
        assert not scan(binary), "Review potential embedded credentials"
        magic,cpu,_,kind,count,size,_,_ = struct.unpack_from("<8I", binary)
        assert (magic,cpu,kind) == (0xfeedfacf,0x100000c,2)
        ptr = 32
        platform = None
        for _ in range(count):
            cmd,length = struct.unpack_from("<2I",binary,ptr)
            assert length >= 8 and length % 4 == 0 and ptr + length <= 32 + size
            if cmd == 0x32:
                platform, minos, sdk = struct.unpack_from("<3I",binary,ptr+8)
                assert minos == 0x00100000
                print(f"iOS SDK {sdk >> 16}.{sdk >> 8 & 255}.{sdk & 255}")
            if cmd == 0x1d:
                assert struct.unpack_from("<I",binary,ptr+12)[0] == 0
            if cmd in {0xc,0x80000018,0x8000001f,0x20,0x80000023}:
                index = struct.unpack_from("<I",binary,ptr+8)[0]
                dylib = binary[ptr+index:ptr+length].split(b"\0",1)[0]
                assert b"MusicCore.framework" not in dylib
            ptr += length
        assert ptr == size+32 and platform == 2
        for symbol in (b"ProbeReleaseTransfer", b"ProbePrepareAccount", b"ProbeFinishAccount", b"ProbeCheckSession", b"ProbeWriteMetadata", b"ProbeFileSpecs", b"ProbeBackgroundPlan", b"https://cdn.jsdelivr.net/gh/meizijiu-18/coda-plugins@main/index.json", b"https://raw.githubusercontent.com/meizijiu-18/coda-plugins/main/index.json", "重新网页登录".encode(), b"ProbeInspectDownload", b"soda.(*Client).DownloadAndDecrypt", b"ProbeSodaAccountOffer", b"ProbeOfferAvailable", b"musiccore-download", b"ProbeSearch", b"ProbeInspect", b"ProbeBegin", b"ProbeStreamHeaders",
                       b"ProbeLoginOpen", b"ProbeRestoreAccount", b"musiccore.sourceEnabled", b"MusicCoreSettings", b"MusicCoreDownload",
                       "平台开关和扫码登录".encode("utf-8")):
            assert symbol in binary, symbol
        print("Coda MC, iOS 16 minimum, arm64, unsigned, native custom-source code present")


if __name__ == "__main__":
    folder = Path(sys.argv[1])
    commit = sys.argv[2]
    assert re.fullmatch("[0-9a-f]{40}", commit)
    script = Path("coda-native/build-app.sh").read_text()
    version, build = re.search(r"MARKETING_VERSION=([0-9]+[.][0-9]+[.][0-9]+) CURRENT_PROJECT_VERSION=([0-9]+)",script).groups()
    name = f"Coda-MusicCore-{version}-unsigned.ipa"
    data = (folder/name).read_bytes()
    digest = hashlib.sha256(data).hexdigest()
    log = (folder/"diagnostics.txt").read_text().splitlines()
    upstream = re.search(r"CODA_REV: ([a-f0-9]{40})",Path(".github/workflows/coda-native-source.yml").read_text())[1]
    assert log[:3] == [f"{digest}  {name}",f"Coda revision: {upstream}",f"Custom source revision: {commit}"]
    required = "MusicCoreRegression MusicCoreAccounts MusicCoreTags MusicCoreTags/mp3 MusicCoreTags/flac MusicCoreTags/m4a ProbePrefix MusicCoreBackgroundPlan NeteaseWebOnly NeteaseDownloadLevels SodaAccountOffer SodaTransfer SodaAccount AccountIsolation Transfers Cancellation RoundTrip KuwoDedicatedFLAC"
    for test in required.split():
        assert any(line.strip().startswith("--- PASS: Test"+test+" ") for line in log), test
    validate(data)
    out = Path("candidate")
    out.mkdir()
    (out/name).write_bytes(data)
    (out/"SHA256SUMS").write_text(f"{digest}  {name}\n")
    (out/"version").write_text("v"+version)
    print(version, build, commit, digest)
