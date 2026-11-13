#!/usr/bin/env bash
# Run from the project folder (college_routine_app):  bash fix_build_memory.sh
# Lowers Gradle's memory use so a 4 GB machine does not freeze while building.
set -e
F=android/gradle.properties
[ -f "$F" ] || { echo "Run this from the college_routine_app folder."; exit 1; }
cp "$F" "$F.backup_before_memory_fix"

# remove the settings we are about to set (keeps all your other lines)
sed -i -e '/^org\.gradle\.jvmargs=/d' \
       -e '/^org\.gradle\.workers\.max=/d' \
       -e '/^org\.gradle\.parallel=/d' \
       -e '/^kotlin\.daemon\.jvmargs=/d' \
       -e '/^kotlin\.compiler\.execution\.strategy=/d' "$F"

cat >> "$F" <<'PROPS'
org.gradle.jvmargs=-Xmx1800m -XX:MaxMetaspaceSize=512m -XX:+UseSerialGC
org.gradle.workers.max=1
org.gradle.parallel=false
kotlin.compiler.execution.strategy=in-process
PROPS

echo "Updated $F (backup saved as $F.backup_before_memory_fix):"
grep -n "^org.gradle\|^kotlin\." "$F"
