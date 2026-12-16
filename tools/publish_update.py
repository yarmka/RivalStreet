#!/usr/bin/env python3
"""
نشر تحديث جديد للعبة على ريبو yarmka/rivalstreet-updates (GitHub Releases).

مثال:
  set GITHUB_TOKEN=xxxx            (ويندوز)      /   export GITHUB_TOKEN=xxxx   (لينكس/ماك)
  python tools/publish_update.py --code 2 --name 1.0.1 \
      --arm64 build/RivalStreet-arm64.apk --arm32 build/RivalStreet-arm32.apk \
      --add "سيارة جديدة" --fix "تقليل اللاج في الغابة"

- --code   لازم يطابق version/code في export_presets (ويكون أكبر من النسخة المثبتة عند اللاعبين).
- --force  يخلي التحديث إجباري.  --min-code N  أي نسخة أقل من N تُجبر على التحديث.
- التوكن من متغير بيئة GITHUB_TOKEN فقط (لا تكتبه داخل الملف). صلاحية التوكن: Contents (Read and write)
  أو classic: repo.
- لازم تكون كل APK موقّعة بنفس الـ keystore، وإلا أندرويد يرفض التحديث.
"""
import argparse
import hashlib
import json
import os
import sys
import urllib.error
import urllib.request

REPO = "yarmka/rivalstreet-updates"
API = "https://api.github.com"
UPLOADS = "https://uploads.github.com"


def api(method, url, token, body=None, headers=None, data=None, length=None):
    h = {
        "Authorization": "Bearer " + token,
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
        "User-Agent": "rivalstreet-publish",
    }
    if headers:
        h.update(headers)
    if body is not None:
        data = json.dumps(body).encode()
        h["Content-Type"] = "application/json"
    if length is not None:
        h["Content-Length"] = str(length)
    req = urllib.request.Request(url, data=data, headers=h, method=method)
    try:
        with urllib.request.urlopen(req, timeout=600) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        sys.exit("GitHub error %s on %s %s:\n%s" % (e.code, method, url, e.read().decode(errors="replace")))


def sha256_of(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def upload(token, upload_url, path, name, ctype):
    size = os.path.getsize(path)
    base = upload_url.split("{")[0]
    with open(path, "rb") as f:
        return api("POST", "%s?name=%s" % (base, name), token, data=f, length=size,
                   headers={"Content-Type": ctype})


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--code", type=int, required=True, help="version code (رقم صحيح يزيد كل تحديث)")
    ap.add_argument("--name", required=True, help="اسم النسخة مثل 1.0.1")
    ap.add_argument("--arm64", help="مسار APK لمعمارية arm64-v8a")
    ap.add_argument("--arm32", help="مسار APK لمعمارية armeabi-v7a")
    ap.add_argument("--add", action="append", default=[], help="شيء انضاف (يظهر أخضر، كرر الخيار لأكثر من سطر)")
    ap.add_argument("--fix", action="append", default=[], help="شيء تصلّح (يظهر عنبري، كرر الخيار لأكثر من سطر)")
    ap.add_argument("--notes", action="append", default=[], help="(قديم) سطر ملاحظة عادي، يُعتبر إضافة")
    ap.add_argument("--force", action="store_true", help="تحديث إجباري")
    ap.add_argument("--min-code", type=int, default=0, help="أقل نسخة مسموحة (الأقل تُجبر على التحديث)")
    ap.add_argument("--dry-run", action="store_true", help="يطبع version.json فقط بدون رفع")
    a = ap.parse_args()

    changes = [{"type": "add", "text": t} for t in a.add + a.notes] + [{"type": "fix", "text": t} for t in a.fix]
    # نص عادي للنسخ القديمة من اللعبة (الإصلاح يبدأ بـ "-")
    legacy = ["+ " + t for t in a.add + a.notes] + ["- " + t for t in a.fix]
    token = os.environ.get("GITHUB_TOKEN", "")
    if not token and not a.dry_run:
        sys.exit("حط التوكن في متغير البيئة GITHUB_TOKEN")
    builds = {}
    if a.arm64:
        builds["arm64-v8a"] = a.arm64
    if a.arm32:
        builds["armeabi-v7a"] = a.arm32
    if not builds:
        sys.exit("لازم تحدد --arm64 أو --arm32 (أو الاثنين)")
    for p in builds.values():
        if not os.path.isfile(p):
            sys.exit("الملف غير موجود: " + p)

    tag = "v" + a.name
    apk = {}
    for abi, path in builds.items():
        asset = "RivalStreet-%s.apk" % abi
        print("sha256 %s ..." % asset)
        apk[abi] = {
            "url": "https://github.com/%s/releases/download/%s/%s" % (REPO, tag, asset),
            "size": os.path.getsize(path),
            "sha256": sha256_of(path),
        }
    manifest = {
        "version_code": a.code,
        "version_name": a.name,
        "force": a.force,
        "min_version_code": a.min_code,
        "notes": "\n".join(legacy),
        "changes": changes,
        "apk": apk,
    }
    text = json.dumps(manifest, ensure_ascii=False, indent=2)
    print(text)
    if a.dry_run:
        return

    # 1) Release كمسودة (حتى ما يصير "latest" قبل ما ترتفع كل الملفات)
    rel = api("POST", "%s/repos/%s/releases" % (API, REPO), token, body={
        "tag_name": tag, "name": "RivalStreet " + a.name, "body": "\n".join(legacy),
        "draft": True, "prerelease": False,
    })
    try:
        for abi, path in builds.items():
            print("رفع RivalStreet-%s.apk ..." % abi)
            upload(token, rel["upload_url"], path, "RivalStreet-%s.apk" % abi, "application/vnd.android.package-archive")
        tmp = "version.json"
        with open(tmp, "w", encoding="utf-8") as f:
            f.write(text)
        upload(token, rel["upload_url"], tmp, "version.json", "application/json")
        os.remove(tmp)
        # 2) نشر الـ Release وجعله latest
        api("PATCH", "%s/repos/%s/releases/%d" % (API, REPO, rel["id"]), token,
            body={"draft": False, "make_latest": "true"})
    except BaseException:
        print("فشل الرفع، أحذف المسودة...")
        api("DELETE", "%s/repos/%s/releases/%d" % (API, REPO, rel["id"]), token)
        raise
    print("تم. اللاعبين بيشوفون التحديث عند فتح اللعبة:")
    print("https://github.com/%s/releases/latest/download/version.json" % REPO)


if __name__ == "__main__":
    main()
