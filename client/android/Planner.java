package io.github.kerysfel.poryadok;

import android.app.Activity;
import android.app.NotificationManager;
import android.content.*;
import android.widget.FrameLayout;
import android.graphics.Color;
import android.net.Uri;
import android.os.*;
import android.view.*;
import android.webkit.*;
import android.widget.Toast;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.Map;

public final class Planner extends Activity {
    private static final String HOME = "https://appassets.androidplatform.net/";
    private static final int IMPORT = 1, EXPORT = 2, NOTIFY = 3;
    private static final Map<String,String> ASSETS = Map.of(
        "index.html","text/html", "app.js","application/javascript", "app.css","text/css",
        "icon-180.png","image/png", "icon-192.png","image/png", "icon-512.png","image/png",
        "manifest.webmanifest","application/manifest+json");
    private WebView web;
    private ValueCallback<Uri[]> picker;
    private String pending;

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        web = new WebView(this);
        web.setBackgroundColor(Color.rgb(245,247,251));
        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(Color.rgb(245,247,251));
        root.addView(web,FrameLayout.LayoutParams.MATCH_PARENT,FrameLayout.LayoutParams.MATCH_PARENT);
        setContentView(root);
        if (Build.VERSION.SDK_INT >= 30) {
            getWindow().setDecorFitsSystemWindows(false);
            root.setOnApplyWindowInsetsListener((v, insets) -> {
                android.graphics.Insets edges = insets.getInsets(WindowInsets.Type.systemBars()
                    | WindowInsets.Type.displayCutout() | WindowInsets.Type.ime());
                v.setPadding(edges.left,edges.top,edges.right,edges.bottom);
                return WindowInsets.CONSUMED;
            });
            getWindow().getInsetsController().setSystemBarsAppearance(
                WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS, WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS);
        }
        WebSettings settings = web.getSettings();
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setBlockNetworkLoads(true);
        web.setWebViewClient(new WebViewClient() {
            @Override public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                return true;
            }
            @Override public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
                String url = request.getUrl().toString();
                if (url.startsWith(HOME)) {
                    String file = url.substring(HOME.length());
                    String mime = ASSETS.get(file);
                    if (mime != null) {
                        try {
                            return new WebResourceResponse(mime,"UTF-8",getAssets().open(file));
                        } catch (IOException ignored) { }
                    }
                }
                return new WebResourceResponse("text/plain","UTF-8",404,"Not found",null,null);
            }
        });
        web.setWebChromeClient(new WebChromeClient() {
            @Override public boolean onShowFileChooser(WebView view, ValueCallback<Uri[]> result, FileChooserParams params) {
                if (picker != null) picker.onReceiveValue(null);
                picker = result;
                Intent select = new Intent(Intent.ACTION_OPEN_DOCUMENT).setType("*/*").addCategory(Intent.CATEGORY_OPENABLE);
                startActivityForResult(select, IMPORT);
                return true;
            }
        });
        web.addJavascriptInterface(new Device(),"AndroidPlanner");
        web.loadUrl(HOME + "index.html");
    }

    private final class Device {
        @JavascriptInterface public String send(String name, String data) {
            switch (name) {
                case "theme":
                    runOnUiThread(() -> {
                        boolean dark = data.equals("dark");
                        ((FrameLayout)web.getParent()).setBackgroundColor(
                            dark ? Color.rgb(20,25,35) : Color.rgb(245,247,251));
                        int light = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS
                            | WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS;
                        getWindow().getInsetsController().setSystemBarsAppearance(dark ? 0 : light,light);
                    });
                    break;
                case "export":
                    runOnUiThread(() -> {
                        pending = data;
                        Intent save = new Intent(Intent.ACTION_CREATE_DOCUMENT).setType("application/json")
                            .addCategory(Intent.CATEGORY_OPENABLE).putExtra(Intent.EXTRA_TITLE,"Poryadok.json");
                        startActivityForResult(save,EXPORT);
                    });
                    break;
                case "copy":
                    getSystemService(ClipboardManager.class).setPrimaryClip(ClipData.newPlainText("Порядок",data));
                    break;
                case "permission":
                    if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS)
                            != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                        runOnUiThread(() -> requestPermissions(new String[]{android.Manifest.permission.POST_NOTIFICATIONS},NOTIFY));
                        return "pending";
                    }
                    if (!getSystemService(NotificationManager.class).areNotificationsEnabled()) return "denied";
                    break;
                case "reminders":
                    if (!Reminders.plan(Planner.this,data)) return "error";
                    break;
                default: return "error";
            }
            return "ok";
        }
    }

    @Override public void onBackPressed() {
        web.evaluateJavascript("window.plannerBack && window.plannerBack()",handled -> {
            if (!"true".equals(handled)) moveTaskToBack(true);
        });
    }

    @Override public void onRequestPermissionsResult(int code,String[] names,int[] results) {
        if (code == NOTIFY) Toast.makeText(this,getSystemService(NotificationManager.class).areNotificationsEnabled()
            ? "Напоминания включены" : "Разрешите уведомления в настройках устройства", Toast.LENGTH_LONG).show();
    }

    @Override protected void onActivityResult(int request,int result,Intent data) {
        super.onActivityResult(request,result,data);
        Uri uri = result == RESULT_OK && data != null ? data.getData() : null;
        if (request == IMPORT && picker != null) {
            picker.onReceiveValue(uri == null ? null : new Uri[]{uri});
            picker = null;
        }
        if (request != EXPORT) return;
        String text = pending;
        pending = null;
        if (uri == null) return;
        if (text == null) {
            Toast.makeText(this,"Повторите сохранение копии",Toast.LENGTH_LONG).show();
            return;
        }
        new Thread(() -> {
            try (OutputStream out=getContentResolver().openOutputStream(uri,"wt")) {
                if (out == null) throw new IOException();
                out.write(text.getBytes(StandardCharsets.UTF_8));
            } catch (Exception e) {
                runOnUiThread(() -> Toast.makeText(this,"Не удалось сохранить копию", Toast.LENGTH_LONG).show());
            }
        }).start();
    }
}
