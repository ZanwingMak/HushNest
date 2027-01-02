package com.hushnest.app;

import android.content.Context;
import android.media.AudioDeviceInfo;
import android.media.AudioManager;
import android.os.Build;
import com.getcapacitor.JSObject;

final class HeadphoneRoute {
    private static String confirmedToken = "";

    /** 确认只绑定当前进程中看到的设备，防止重启后复用系统编号。 */
    static void confirm(AudioDeviceInfo device) {
        confirmedToken = device == null ? "" : token(device);
    }

    static boolean eligible(AudioDeviceInfo d) {
        int t = d.getType();
        return t == AudioDeviceInfo.TYPE_WIRED_HEADPHONES || t == AudioDeviceInfo.TYPE_WIRED_HEADSET ||
            t == AudioDeviceInfo.TYPE_USB_HEADSET || t == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
            (Build.VERSION.SDK_INT >= 28 && t == AudioDeviceInfo.TYPE_HEARING_AID) ||
            (Build.VERSION.SDK_INT >= 31 && t == AudioDeviceInfo.TYPE_BLE_HEADSET);
    }
    static boolean wireless(AudioDeviceInfo d) {
        int t = d.getType(); return t == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
            (Build.VERSION.SDK_INT >= 28 && t == AudioDeviceInfo.TYPE_HEARING_AID) ||
            (Build.VERSION.SDK_INT >= 31 && t == AudioDeviceInfo.TYPE_BLE_HEADSET);
    }
    static String token(AudioDeviceInfo d) { return d.getId() + ":" + d.getType(); }
    /** 只有用户显式选择外放时才允许内置扬声器。 */
    static boolean speaker(Context context) {
        return "speaker".equals(RestService.prefs(context).getString("output", ""));
    }

    /** 两种模式独立筛选，耳机断开不回退到扬声器。 */
    static AudioDeviceInfo candidate(Context context) {
        AudioManager audio = (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
        // Never guess between multiple outputs (e.g. a wired headset and a Bluetooth speaker).
        boolean loud = speaker(context);
        AudioDeviceInfo result = null;
        for (AudioDeviceInfo d : audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS)) {
            if (loud ? d.getType() == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER : eligible(d)) { if (result != null) return null; result = d; }
        }
        return result;
    }
    static AudioDeviceInfo approved(Context context) {
        AudioDeviceInfo d = candidate(context);
        if (d == null || !confirmedToken.equals(token(d))) confirm(null);
        if (d == null || (wireless(d) && confirmedToken.isEmpty())) return null;
        return d;
    }
    static JSObject snapshot(Context context) {
        AudioDeviceInfo d = candidate(context);
        JSObject result = new JSObject();
        result.put("speaker", speaker(context));
        result.put("connected", approved(context) != null);
        result.put("verified", d != null && !wireless(d));
        result.put("name", d == null ? "" : d.getProductName().toString());
        result.put("token", d == null ? "" : token(d));
        return result;
    }
}
