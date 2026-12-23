package com.invosplit.appdeck_sdk;

import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.res.Resources;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.telephony.TelephonyManager;
import androidx.annotation.NonNull;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.io.File;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** The parts of the SDK only the phone itself can do: its key, its details and small private files. */
public final class AppdeckSdkPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {
    private final Handler main = new Handler(Looper.getMainLooper());
    private ExecutorService worker;
    private MethodChannel channel;
    private Context context;
    private InstallKey key;

    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        key = new InstallKey(context);
        worker = Executors.newSingleThreadExecutor();
        channel = new MethodChannel(binding.getBinaryMessenger(), "appdeck_sdk");
        channel.setMethodCallHandler(this);
    }

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
        worker.shutdown();
    }

    /** Signing and files can take a moment, so nothing here runs on the screen's own thread. */
    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        worker.execute(() -> {
            try {
                Object out = answer(call);
                main.post(() -> {
                    if (out == this) result.notImplemented();
                    else result.success(out);
                });
            } catch (Exception e) {
                main.post(() -> result.error("appdeck", e.getClass().getSimpleName() + ": " + e.getMessage(), null));
            }
        });
    }

    private Object answer(MethodCall call) throws Exception {
        switch (call.method) {
            case "info":
                return info();
            case "key":
                return key.read(Boolean.TRUE.equals(call.argument("reset")), Boolean.TRUE.equals(call.argument("software")));
            case "sign":
                byte[] data = call.argument("data");
                return key.sign(data);
            case "read":
                File f = file(call);
                return f.exists() ? new String(Files.read(f), StandardCharsets.UTF_8) : null;
            case "write":
                String text = call.argument("text");
                if (text == null) return file(call).delete();
                Files.write(file(call), text.getBytes(StandardCharsets.UTF_8));
                return true;
            default:
                return this;
        }
    }

    private File file(MethodCall call) {
        String name = call.argument("name");
        if (name == null || !name.matches("[a-z_]{1,30}")) throw new IllegalArgumentException("Bad file name");
        return new File(context.getNoBackupFilesDir(), "appdeck_" + name + ".json");
    }

    private Map<String, Object> info() throws Exception {
        PackageInfo p = context.getPackageManager().getPackageInfo(context.getPackageName(), 0);
        Locale locale = Resources.getSystem().getConfiguration().getLocales().get(0);
        Map<String, Object> out = new HashMap<>();
        out.put("os", "android");
        out.put("os_version", Build.VERSION.RELEASE);
        out.put("device", Build.MODEL);
        out.put("brand", brand());
        out.put("version", p.versionName == null ? "" : p.versionName);
        out.put("package", context.getPackageName());
        out.put("country", country(locale));
        out.put("language", locale.getLanguage());
        out.put("debug", (context.getApplicationInfo().flags & ApplicationInfo.FLAG_DEBUGGABLE) != 0);
        return out;
    }

    /** The name people know, like Infinix or Redmi. The manufacturer's name is often a company title. */
    private static String brand() {
        String b = Build.BRAND == null || Build.BRAND.isEmpty() ? "Unknown" : Build.BRAND;
        return b.substring(0, 1).toUpperCase(Locale.ROOT) + b.substring(1);
    }

    /** From the mobile network or SIM card, which needs no permission, else from the phone's region setting. */
    private String country(Locale locale) {
        String found = "";
        try {
            TelephonyManager t = (TelephonyManager) context.getSystemService(Context.TELEPHONY_SERVICE);
            found = t.getNetworkCountryIso();
            if (found == null || found.length() != 2) found = t.getSimCountryIso();
        } catch (Exception ignored) {
            // A tablet without a phone part.
        }
        return (found != null && found.length() == 2 ? found : locale.getCountry()).toUpperCase(Locale.ROOT);
    }
}
