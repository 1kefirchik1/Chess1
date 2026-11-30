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
        versionName = "1.0.${buildNumber}"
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
    lint { checkReleaseBuilds = false }
}
GRADLE

cat > $MAIN/AndroidManifest.xml <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.INTERNET" />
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

cat > $MAIN/java/com/sora/chess/MainActivity.java <<'JAVA'
package com.sora.chess;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.webkit.JavascriptInterface;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.HashMap;

/** Показывает приложение из файлов внутри APK. */
public class MainActivity extends Activity {
    private static final String HOST = "appassets.androidplatform.net";
    private WebView web;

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
        web.destroy();
        super.onDestroy();
    }

    private class Bridge {
        @JavascriptInterface
        public void copy(String text) {
            ClipboardManager clipboard = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
            clipboard.setPrimaryClip(ClipData.newPlainText("PGN", text));
        }
    }
}
JAVA
echo "Проект готов: $OUT"
