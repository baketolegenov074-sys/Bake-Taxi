#!/usr/bin/env python3
"""Configure the generated Flutter Android app for the shared BAKE release key."""
from pathlib import Path
import re
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
is_kts = path.suffix == ".kts"

if is_kts:
    block = """
    signingConfigs {
        create("release") {
            val keyPath = System.getenv("KEYSTORE_PATH")
            if (!keyPath.isNullOrBlank()) {
                storeFile = file(keyPath)
                storePassword = System.getenv("KEYSTORE_PASSWORD")
                keyAlias = System.getenv("KEY_ALIAS")
                keyPassword = System.getenv("KEY_PASSWORD")
            }
        }
    }
"""
    text, n = re.subn(r"(\n\s*buildTypes\s*\{)", block + r"\1", text, count=1)
    if n != 1:
        raise SystemExit("Could not insert release signingConfigs into Kotlin Gradle file")
    text, n = re.subn(
        r"signingConfig\s*=\s*signingConfigs\.getByName\(\"debug\"\)",
        'signingConfig = if (System.getenv("KEYSTORE_PATH").isNullOrBlank()) signingConfigs.getByName("debug") else signingConfigs.getByName("release")',
        text, count=1
    )
    if n != 1:
        text, n = re.subn(
            r"(release\s*\{)",
            r'\1\n            signingConfig = if (System.getenv("KEYSTORE_PATH").isNullOrBlank()) signingConfigs.getByName("debug") else signingConfigs.getByName("release")',
            text, count=1
        )
    if n != 1:
        raise SystemExit("Could not configure release build signing in Kotlin Gradle file")
else:
    block = """
    signingConfigs {
        release {
            def keyPath = System.getenv("KEYSTORE_PATH")
            if (keyPath != null && !keyPath.isBlank()) {
                storeFile file(keyPath)
                storePassword System.getenv("KEYSTORE_PASSWORD")
                keyAlias System.getenv("KEY_ALIAS")
                keyPassword System.getenv("KEY_PASSWORD")
            }
        }
    }
"""
    text, n = re.subn(r"(\n\s*buildTypes\s*\{)", block + r"\1", text, count=1)
    if n != 1:
        raise SystemExit("Could not insert release signingConfigs into Groovy Gradle file")
    text, n = re.subn(
        r"signingConfig\s*=\s*signingConfigs\.debug",
        'signingConfig = (System.getenv("KEYSTORE_PATH") ? signingConfigs.release : signingConfigs.debug)',
        text, count=1
    )
    if n != 1:
        text, n = re.subn(
            r"(release\s*\{)",
            r'\1\n            signingConfig = (System.getenv("KEYSTORE_PATH") ? signingConfigs.release : signingConfigs.debug)',
            text, count=1
        )
    if n != 1:
        raise SystemExit("Could not configure release build signing in Groovy Gradle file")

path.write_text(text, encoding="utf-8")
print(f"Configured {path} for shared release signing (debug fallback when no key is present).")
