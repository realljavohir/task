import sys
import shutil
from pathlib import Path

root = Path(__file__).resolve().parent.parent
app = Path(sys.argv[1])
main = app / "android/app/src/main"

# ---------- AndroidManifest ----------
mf = main / "AndroidManifest.xml"
s = mf.read_text()

perms = """    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
    <uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED"/>
    <uses-permission android:name="android.permission.VIBRATE"/>
    <uses-permission android:name="android.permission.SCHEDULE_EXACT_ALARM"/>
    <uses-permission android:name="android.permission.USE_EXACT_ALARM"/>
"""

receivers = """
        <receiver android:exported="false" android:name="com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver" />
        <receiver android:exported="false" android:name="com.dexterous.flutterlocalnotifications.ActionBroadcastReceiver" />
        <receiver android:exported="false" android:name="com.dexterous.flutterlocalnotifications.ScheduledNotificationBootReceiver">
            <intent-filter>
                <action android:name="android.intent.action.BOOT_COMPLETED"/>
                <action android:name="android.intent.action.MY_PACKAGE_REPLACED"/>
                <action android:name="android.intent.action.QUICKBOOT_POWERON"/>
                <action android:name="com.htc.intent.action.QUICKBOOT_POWERON"/>
            </intent-filter>
        </receiver>
        <receiver android:name=".TaskWidgetProvider" android:exported="true">
            <intent-filter>
                <action android:name="android.appwidget.action.APPWIDGET_UPDATE"/>
            </intent-filter>
            <meta-data android:name="android.appwidget.provider" android:resource="@xml/task_widget_info"/>
        </receiver>
    """

assert "<application" in s and "</application>" in s, "Manifest tuzilishi kutilganidek emas"
s = s.replace("<application", perms + "    <application", 1)
s = s.replace("</application>", receivers + "</application>", 1)
s = s.replace('android:label="vazifa_eslatma"', 'android:label="Vazifa eslatma"')
mf.write_text(s)

# ---------- build.gradle (desugaring) ----------
gradle = app / "android/app/build.gradle"
assert gradle.exists(), "build.gradle topilmadi (Flutter versiyasini tekshiring)"
g = gradle.read_text()
assert "compileOptions {" in g
g = g.replace("compileOptions {", "compileOptions {\n        coreLibraryDesugaringEnabled true", 1)
g += "\ndependencies {\n    coreLibraryDesugaring 'com.android.tools:desugar_jdk_libs:2.0.4'\n}\n"
gradle.write_text(g)

# ---------- Widget fayllari ----------
kt_dir = main / "kotlin/com/javohir/vazifa_eslatma"
kt_dir.mkdir(parents=True, exist_ok=True)
shutil.copy(root / "android_overrides/TaskWidgetProvider.kt", kt_dir / "TaskWidgetProvider.kt")
shutil.copytree(root / "android_overrides/res", main / "res", dirs_exist_ok=True)

print("Android sozlandi")
