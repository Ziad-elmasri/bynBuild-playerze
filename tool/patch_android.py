"""Applies Playerze's native code and settings to the generated Android project."""
import pathlib
import re
import shutil

root = pathlib.Path(__file__).resolve().parent.parent
main = root / "android/app/src/main"

kotlin = main / "kotlin/com/ziadelmasri/playerze"
kotlin.mkdir(parents=True, exist_ok=True)
for f in (root / "native").glob("*.kt"):
    shutil.copy(f, kotlin / f.name)
(main / "res/drawable").mkdir(parents=True, exist_ok=True)
shutil.copytree(root / "native/res", main / "res", dirs_exist_ok=True)

# The app font is registered in pubspec.yaml; the widgets need their own copy.
fonts = sorted(f for f in (root / "font").glob("*") if f.suffix.lower() in (".ttf", ".otf"))
if fonts:
    # The widgets use the same font.
    (main / "res/font").mkdir(parents=True, exist_ok=True)
    shutil.copy(fonts[0], main / f"res/font/app_font{fonts[0].suffix.lower()}")
    for layout in (main / "res/layout").glob("w_*.xml"):
        layout.write_text(layout.read_text().replace("<TextView", '<TextView android:fontFamily="@font/app_font"'))


def sub(text, pattern, repl):
    text, n = re.subn(pattern, lambda m: repl, text, count=1)
    if not n:
        raise SystemExit(f"patch failed: {pattern}")
    return text


manifest = main / "AndroidManifest.xml"
m = manifest.read_text()
perms = [
    "INTERNET", "ACCESS_NETWORK_STATE", "FOREGROUND_SERVICE", "FOREGROUND_SERVICE_MEDIA_PLAYBACK",
    "POST_NOTIFICATIONS", "ACCESS_WIFI_STATE", "CHANGE_WIFI_STATE", "CHANGE_NETWORK_STATE", "ACCESS_FINE_LOCATION", "RECORD_AUDIO", "NEARBY_WIFI_DEVICES", "WAKE_LOCK", "MODIFY_AUDIO_SETTINGS",
    "READ_MEDIA_AUDIO", "READ_MEDIA_VIDEO", "MANAGE_EXTERNAL_STORAGE", "WRITE_SETTINGS", "CAMERA",
    "REQUEST_INSTALL_PACKAGES", "RECEIVE_BOOT_COMPLETED",
]
lines = [f'<uses-permission android:name="android.permission.{p}"/>' for p in perms]
lines += [
    '<uses-feature android:name="android.hardware.camera" android:required="false"/>',
    '<uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32"/>',
    '<uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="29"/>',
]
m = sub(m, r"<application", "\n    ".join(lines) + '\n    <application android:requestLegacyExternalStorage="true"')
m = sub(m, r'android:label="[^"]*"', 'android:label="Playerze"')
m = sub(m, r'android:icon="[^"]*"', 'android:icon="@mipmap/pz_launcher"')
# The MP3 library has its own label and icon; ours win.
if "xmlns:tools=" not in m:
    m = sub(m, r"<manifest ", '<manifest xmlns:tools="http://schemas.android.com/tools" ')
m = sub(m, r'<application ', '<application tools:replace="android:label,android:icon" ')
# One instance only, so reopening always returns to the running player.
m = m.replace('android:launchMode="singleTop"', 'android:launchMode="singleTask"')
m = m.replace('android:taskAffinity=""', '')
m = sub(m, r'android:name="\.MainActivity"',
        'android:name=".MainActivity"\n            android:supportsPictureInPicture="true"\n            android:resizeableActivity="true"')
view = """<intent-filter>
                <action android:name="android.intent.action.VIEW"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <data android:scheme="content"/>
                <data android:scheme="file"/>
                <data android:mimeType="audio/*"/>
                <data android:mimeType="video/*"/>
            </intent-filter>
            <intent-filter>
                <action android:name="android.intent.action.SEND"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <data android:mimeType="text/plain"/>
            </intent-filter>
        </activity>
        <service android:name=".PlaybackService" android:exported="false"
            android:foregroundServiceType="mediaPlayback"/>
        <receiver android:name=".InstallReceiver" android:exported="false"/>"""
for kind, label in [("Flex", "مرنة"), ("Square", "مربعة"), ("Bar", "شريط"), ("Card", "كارت"), ("Mini", "مشغل صغير")]:
    view += f"""
        <receiver android:name=".Widget{kind}" android:exported="false" android:label="Playerze {label}">
            <intent-filter><action android:name="android.appwidget.action.APPWIDGET_UPDATE"/></intent-filter>
            <meta-data android:name="android.appwidget.provider" android:resource="@xml/w_{kind.lower()}_info"/>
        </receiver>"""
m = sub(m, r"</activity>", view)
manifest.write_text(m)

# Some transitive plugins need AGP 8.12.1 or newer.
settings = root / "android/settings.gradle.kts"
s = settings.read_text()
found = re.search(r'id\("com\.android\.application"\) version "([\d.]+)"', s)
if found and tuple(map(int, found.group(1).split("."))) < (8, 12, 1):
    s = s.replace(found.group(0), 'id("com.android.application") version "8.12.1"')
    settings.write_text(s)

gradle = root / "android/app/build.gradle.kts"
gradle.write_text(gradle.read_text() + """
android {
    buildTypes {
        getByName("release") {
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}
""")
# JitPack hosts the MP3 encoder (LAME) wrapper.
root_gradle = root / "android/build.gradle.kts"
if root_gradle.exists() and "jitpack.io" not in root_gradle.read_text():
    root_gradle.write_text(root_gradle.read_text().replace(
        "mavenCentral()", 'mavenCentral()\n        maven { url = uri("https://jitpack.io") }', 1))
gradle.write_text(gradle.read_text() + """
dependencies {
    // The wrapper drags in the old support library, which clashes with AndroidX.
    implementation("androidx.work:work-runtime-ktx:2.9.1")
    implementation("com.github.NorthernCaptain:TAndroidLame:1.1") {
        exclude(group = "com.android.support")
    }
}
""")
if root_gradle.exists() and "jitpack.io" not in root_gradle.read_text():
    raise SystemExit("could not add jitpack to android/build.gradle.kts")
# One fixed signing key, so every new build installs over the old one.
if not (root / "native/debug.keystore").exists():
    raise SystemExit("native/debug.keystore is missing: upload it with the project")
gradle.write_text(gradle.read_text() + """
android {
    signingConfigs {
        getByName("debug") {
            storeFile = rootProject.file("../native/debug.keystore")
            storePassword = "android"
            keyAlias = "androiddebugkey"
            keyPassword = "android"
        }
    }
}
""")
print("Android project patched")
