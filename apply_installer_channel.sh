#!/usr/bin/env bash
# Run from the project folder (college_routine_app):  bash apply_installer_channel.sh
# Replaces MainActivity.kt with a version that can ask Android whether this app may install
# other apps ("Install unknown apps") and open that settings page. Needed by the in-app updater.
set -e
F=$(find android/app/src/main -name MainActivity.kt | head -n 1)
[ -n "$F" ] || { echo "MainActivity.kt not found. Run this from the college_routine_app folder."; exit 1; }
PKG=$(grep -m1 '^package ' "$F" | sed 's/package //; s/[[:space:]]//g')
[ -n "$PKG" ] || { echo "Could not read the package name from $F"; exit 1; }
cp "$F" "$F.backup_before_updater"
cat > "$F" <<KT
package $PKG

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "rgc/install")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "canInstall" -> result.success(
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
                            packageManager.canRequestPackageInstalls() else true
                    )
                    "openSettings" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            val i = Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:\$packageName")
                            )
                            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(i)
                        }
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
KT
echo "Updated $F (package $PKG). Backup: $F.backup_before_updater"
