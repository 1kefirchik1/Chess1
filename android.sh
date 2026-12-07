#!/usr/bin/env bash
# Собирает из файлов приложения Android-проект в папке android-app.
# Запускается на GitHub (см. .github/workflows/build-apk.yml).
set -euo pipefail
OUT=android-app
MAIN=$OUT/app/src/main
for f in index.html icon-192.png; do
  [ -f "$f" ] || { echo "Нет файла $f в корне репозитория"; exit 1; }
done
mkdir -p $MAIN/java/com/sora/chess $MAIN/assets $MAIN/res/values $MAIN/res/mipmap-xxxhdpi

cp index.html $MAIN/assets/index.html
cp icon-192.png $MAIN/assets/icon-192.png
cp icon-192.png $MAIN/res/mipmap-xxxhdpi/ic_launcher.png

# Сильный движок кладём внутрь APK (Stockfish.js 10.0.2, лицензия GPL-3.0).
# Если скачать не вышло, приложение загрузит его из интернета при запуске.
if curl -fsSL --retry 3 -o stockfish.download \
  https://cdnjs.cloudflare.com/ajax/libs/stockfish.js/10.0.2/stockfish.js; then
  mv stockfish.download $MAIN/assets/stockfish.js
else
  echo "Stockfish не скачался, собираю без него"
fi

# Настоящий Stockfish 19 (C++) собираем из исходников под Android (64-bit ARM).
# Нейросеть встроена в движок, поэтому APK получается около 100 МБ.
# Если сборка не удалась, приложение работает на запасном движке Stockfish.js.
build_native() {
  local ndk="${ANDROID_NDK_LATEST_HOME:-${ANDROID_NDK_HOME:-}}"
  [ -d "$ndk" ] || { echo "NDK не найден"; return 1; }
  git clone --depth 1 --branch sf_19 https://github.com/official-stockfish/Stockfish.git stockfish-src || return 1
  local bin="$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin"
  ( cd stockfish-src/src && export PATH="$bin:$PATH" &&
    make -j"$(nproc)" net &&
    { make -j"$(nproc)" build ARCH=arm64-universal COMP=ndk ||
      { make clean; make -j"$(nproc)" build ARCH=armv8 COMP=ndk; }; } &&
    llvm-strip stockfish ) || return 1
  mkdir -p $MAIN/jniLibs/arm64-v8a
  cp stockfish-src/src/stockfish $MAIN/jniLibs/arm64-v8a/libstockfish.so
  ls -l $MAIN/jniLibs/arm64-v8a/libstockfish.so
}
if build_native; then
  echo "Родной Stockfish 19 собран"
else
  echo "Родной Stockfish не собрался, будет запасной движок"
  rm -rf $MAIN/jniLibs
fi

# Постоянный ключ подписи из секрета репозитория (необязательно).
if [ -n "${SIGNING_KEY:-}" ]; then
  printf '%s' "$SIGNING_KEY" | tr -d '[:space:]' | base64 -d > $OUT/app/sora.p12
  echo "Подписываю постоянным ключом"
else
  echo "Секрет SIGNING_KEY не задан: подписываю временным ключом"
fi

cat > $OUT/settings.gradle <<'GRADLE'
pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }
dependencyResolutionManagement { repositories { google(); mavenCentral() } }
rootProject.name = 'SoraChess'
include ':app'
GRADLE

cat > $OUT/build.gradle <<'GRADLE'
plugins { id 'com.android.application' version '8.13.0' apply false }
GRADLE

cat > $OUT/app/build.gradle <<'GRADLE'
plugins { id 'com.android.application' }

def key = file('sora.p12')
def buildNumber = (System.getenv('GITHUB_RUN_NUMBER') ?: '1').toInteger()

android {
    namespace = 'com.sora.chess'
    compileSdk = 36
    defaultConfig {
        applicationId = 'com.sora.chess'
        minSdk = 24
        targetSdk = 34
        versionCode = buildNumber
        versionName = "4.1.${buildNumber}"
    }
    signingConfigs {
        if (key.exists()) {
            sora {
                storeFile = key
                storeType = 'pkcs12'
                storePassword = 'sorachess'
                keyAlias = 'sora'
                keyPassword = 'sorachess'
            }
        }
    }
    buildTypes {
        release {
            minifyEnabled = false
            signingConfig = key.exists() ? signingConfigs.sora : signingConfigs.debug
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    packaging { jniLibs { useLegacyPackaging = true } }
    lint { checkReleaseBuilds = false }
}
GRADLE

cat > $MAIN/AndroidManifest.xml <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.INTERNET" />
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
    <uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED" />
    <application
        android:allowBackup="true"
        android:icon="@mipmap/ic_launcher"
        android:label="@string/app_name"
        android:theme="@style/AppTheme">
        <activity
            android:name=".MainActivity"
            android:exported="true"
            android:screenOrientation="portrait"
            android:windowSoftInputMode="adjustResize"
            android:configChanges="orientation|screenSize|smallestScreenSize|screenLayout|keyboard|keyboardHidden|uiMode|density|fontScale">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>
        <receiver android:name=".ReminderReceiver" android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.BOOT_COMPLETED" />
            </intent-filter>
        </receiver>
    </application>
</manifest>
XML

cat > $MAIN/res/values/strings.xml <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <string name="app_name">Обучение шахматам</string>
</resources>
XML

cat > $MAIN/res/values/styles.xml <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <style name="AppTheme" parent="android:Theme.Material.NoActionBar">
        <item name="android:windowBackground">@android:color/black</item>
        <item name="android:statusBarColor">#161512</item>
        <item name="android:navigationBarColor">#161512</item>
    </style>
</resources>
XML

cat > $MAIN/java/com/sora/chess/ReminderReceiver.java <<'JAVA'
package com.sora.chess;

import android.app.AlarmManager;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Build;
import java.util.Calendar;

/** Ежедневное напоминание о тренировке. */
public class ReminderReceiver extends BroadcastReceiver {
    static final String PREFS = "sora_reminder";
    static final String CHANNEL = "sora_reminders";

    static PendingIntent alarmIntent(Context c) {
        Intent i = new Intent(c, ReminderReceiver.class);
        i.setAction("com.sora.chess.REMIND");
        return PendingIntent.getBroadcast(c, 1, i, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
    }

    /** hour от 0 до 23 включает напоминание, отрицательное число выключает. */
    static void schedule(Context c, int hour, String text) {
        SharedPreferences sp = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        sp.edit().putInt("hour", hour).putString("text", text == null ? "" : text).apply();
        AlarmManager am = (AlarmManager) c.getSystemService(Context.ALARM_SERVICE);
        if (am == null) return;
        am.cancel(alarmIntent(c));
        if (hour < 0) return;
        Calendar t = Calendar.getInstance();
        t.set(Calendar.HOUR_OF_DAY, hour);
        t.set(Calendar.MINUTE, 0);
        t.set(Calendar.SECOND, 0);
        t.set(Calendar.MILLISECOND, 0);
        if (t.getTimeInMillis() <= System.currentTimeMillis()) t.add(Calendar.DAY_OF_YEAR, 1);
        am.setInexactRepeating(AlarmManager.RTC_WAKEUP, t.getTimeInMillis(), AlarmManager.INTERVAL_DAY, alarmIntent(c));
    }

    @Override
    public void onReceive(Context c, Intent intent) {
        SharedPreferences sp = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        int hour = sp.getInt("hour", -1);
        if (hour < 0) return;
        if (Intent.ACTION_BOOT_COMPLETED.equals(intent.getAction())) {
            schedule(c, hour, sp.getString("text", ""));
            return;
        }
        NotificationManager nm = (NotificationManager) c.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm == null) return;
        Notification.Builder b;
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(new NotificationChannel(CHANNEL, "Напоминания", NotificationManager.IMPORTANCE_DEFAULT));
            b = new Notification.Builder(c, CHANNEL);
        } else {
            b = new Notification.Builder(c);
        }
        String text = sp.getString("text", "");
        if (text.isEmpty()) text = "Время тренировки: задача дня и партия с ботом ждут.";
        PendingIntent open = PendingIntent.getActivity(c, 2, new Intent(c, MainActivity.class),
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        b.setSmallIcon(android.R.drawable.ic_dialog_info).setContentTitle("Обучение шахматам")
                .setContentText(text).setContentIntent(open).setAutoCancel(true);
        nm.notify(1, b.build());
    }
}
JAVA

cat > $MAIN/java/com/sora/chess/MainActivity.java <<'JAVA'
package com.sora.chess;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.webkit.JavascriptInterface;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import org.json.JSONObject;
import java.io.BufferedReader;
import java.io.ByteArrayInputStream;
import java.io.File;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.HashMap;

/** Показывает приложение из файлов внутри APK. */
public class MainActivity extends Activity {
    private static final String HOST = "appassets.androidplatform.net";
    private WebView web;
    private volatile Process engine;
    private OutputStream engineOut;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        web = new WebView(this);
        web.setBackgroundColor(0xFF161512);
        setContentView(web);

        WebSettings settings = web.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);

        web.addJavascriptInterface(new Bridge(), "SoraAndroid");
        web.setWebChromeClient(new WebChromeClient());
        web.setWebViewClient(new WebViewClient() {
            @Override
            public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
                Uri url = request.getUrl();
                if (!HOST.equals(url.getHost())) return null;
                String path = url.getPath() == null ? "" : url.getPath().replaceFirst("^/", "");
                if (path.isEmpty()) path = "index.html";
                HashMap<String, String> headers = new HashMap<>();
                headers.put("Access-Control-Allow-Origin", "*");
                try {
                    InputStream in = getAssets().open(path);
                    return new WebResourceResponse(mime(path), "UTF-8", 200, "OK", headers, in);
                } catch (IOException e) {
                    return new WebResourceResponse("text/plain", "UTF-8", 404, "Not Found", headers,
                            new ByteArrayInputStream(new byte[0]));
                }
            }

            @Override
            public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                if (HOST.equals(request.getUrl().getHost())) return false;
                try {
                    startActivity(new Intent(Intent.ACTION_VIEW, request.getUrl()));
                } catch (ActivityNotFoundException ignored) {
                }
                return true;
            }
        });
        web.loadUrl("https://" + HOST + "/index.html");
    }

    private static String mime(String path) {
        if (path.endsWith(".html")) return "text/html";
        if (path.endsWith(".js")) return "text/javascript";
        if (path.endsWith(".png")) return "image/png";
        return "application/octet-stream";
    }

    /** Кнопка «Назад» телефона сначала возвращает на экран назад внутри приложения. */
    @Override
    public void onBackPressed() {
        web.evaluateJavascript(
                "(function(){var b=document.getElementById('back');if(b&&!b.hidden){b.click();return true}return false})()",
                handled -> {
                    if (!"true".equals(handled)) moveTaskToBack(true);
                });
    }

    @Override
    protected void onPause() {
        super.onPause();
        web.onPause();
    }

    @Override
    protected void onResume() {
        super.onResume();
        web.onResume();
    }

    @Override
    protected void onDestroy() {
        new Bridge().engineStop();
        web.destroy();
        super.onDestroy();
    }

    private class Bridge {
        @JavascriptInterface
        public void copy(String text) {
            ClipboardManager clipboard = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
            clipboard.setPrimaryClip(ClipData.newPlainText("PGN", text));
        }

        /** Запускает родной Stockfish. Возвращает false, если его нет в APK или он не стартовал. */
        /** Ежедневное напоминание: час 0–23 включает, -1 выключает. */
        @JavascriptInterface
        public void reminderSet(final int hour, final String text) {
            runOnUiThread(() -> {
                if (hour >= 0 && Build.VERSION.SDK_INT >= 33
                        && checkSelfPermission("android.permission.POST_NOTIFICATIONS") != PackageManager.PERMISSION_GRANTED) {
                    requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"}, 7);
                }
                ReminderReceiver.schedule(MainActivity.this, hour, text);
            });
        }

        @JavascriptInterface
        public synchronized boolean engineStart() {
            engineStop();
            File bin = new File(getApplicationInfo().nativeLibraryDir, "libstockfish.so");
            if (!bin.exists()) return false;
            try {
                Process p = new ProcessBuilder(bin.getAbsolutePath()).redirectErrorStream(true).start();
                engine = p;
                engineOut = p.getOutputStream();
                final BufferedReader r = new BufferedReader(new InputStreamReader(p.getInputStream(), "UTF-8"));
                final Process mine = p;
                Thread t = new Thread(() -> {
                    try {
                        String line;
                        while ((line = r.readLine()) != null) {
                            if (line.startsWith("info") && !(line.contains(" score ") && line.contains(" pv "))) continue;
                            final String q = JSONObject.quote(line);
                            runOnUiThread(() -> {
                                if (engine == mine && web != null)
                                    web.evaluateJavascript("window.__sfLine&&window.__sfLine(" + q + ")", null);
                            });
                        }
                    } catch (IOException ignored) {
                    }
                });
                t.setDaemon(true);
                t.start();
                int cores = Math.max(1, Math.min(4, Runtime.getRuntime().availableProcessors() - 1));
                engineSend("setoption name Threads value " + cores);
                engineSend("setoption name Hash value 128");
                return true;
            } catch (Exception e) {
                engine = null;
                engineOut = null;
                return false;
            }
        }

        @JavascriptInterface
        public synchronized void engineSend(String cmd) {
            if (engineOut == null) return;
            try {
                engineOut.write((cmd + "\n").getBytes("UTF-8"));
                engineOut.flush();
            } catch (IOException ignored) {
            }
        }

        @JavascriptInterface
        public synchronized void engineStop() {
            if (engine != null) {
                try {
                    engineSend("quit");
                } finally {
                    engine.destroy();
                    engine = null;
                    engineOut = null;
                }
            }
        }
    }
}
JAVA
echo "Проект готов: $OUT"
