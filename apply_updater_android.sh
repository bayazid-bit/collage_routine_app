#!/usr/bin/env bash
# Run from the project folder (college_routine_app):  bash apply_updater_android.sh
# Adds what the in-app updater needs on Android: the install permission, a file provider and
# an install-result receiver in AndroidManifest.xml, and res/xml/filepaths.xml.
set -e
M=android/app/src/main/AndroidManifest.xml
[ -f "$M" ] || { echo "Run this from the college_routine_app folder."; exit 1; }
cp "$M" "$M.backup_before_updater"

mkdir -p android/app/src/main/res/xml
cat > android/app/src/main/res/xml/filepaths.xml <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<paths xmlns:android="http://schemas.android.com/apk/res/android">
    <files-path name="internal_apk_storage" path="ota_update/"/>
</paths>
XML

python3 - "$M" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()

if "android.permission.REQUEST_INSTALL_PACKAGES" not in s:
    i = s.index("<application")
    s = s[:i] + '<uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES"/>\n    ' + s[i:]

if "sk.fourq.otaupdate.OtaUpdateFileProvider" not in s:
    block = '''
        <provider
            android:name="sk.fourq.otaupdate.OtaUpdateFileProvider"
            android:authorities="${applicationId}.ota_update_provider"
            android:exported="false"
            android:grantUriPermissions="true">
            <meta-data
                android:name="android.support.FILE_PROVIDER_PATHS"
                android:resource="@xml/filepaths" />
        </provider>
        <receiver
            android:name="sk.fourq.otaupdate.InstallResultReceiver"
            android:exported="false">
            <intent-filter>
                <action android:name="${applicationId}.ACTION_INSTALL_COMPLETE"/>
            </intent-filter>
        </receiver>
'''
    j = s.rindex("</application>")
    s = s[:j] + block + "    " + s[j:]
open(p, "w", encoding="utf-8").write(s)
print("AndroidManifest.xml updated")
PY
grep -n "REQUEST_INSTALL_PACKAGES\|ota_update_provider\|InstallResultReceiver" "$M"
echo "Done. Backup saved as $M.backup_before_updater"
