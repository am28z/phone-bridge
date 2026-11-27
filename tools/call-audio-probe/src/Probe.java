import android.media.AudioAttributes;
import android.media.AudioDeviceInfo;
import android.media.AudioFormat;
import android.media.AudioManager;
import android.media.AudioRecord;
import android.media.AudioTrack;
import android.media.MediaRecorder;
import android.app.Application;
import android.content.AttributionSource;
import android.content.Context;
import android.content.ContextWrapper;
import android.content.pm.ApplicationInfo;
import android.os.Looper;
import android.os.Process;

import java.io.FileOutputStream;
import java.io.RandomAccessFile;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;

/**
 * Call-audio probe for Phone Bridge Phase 2. Runs as the shell user through app_process
 * during a live call and reports which capture and injection paths this phone supports.
 *
 * Modes:
 *   query                 print the Samsung call_forwarding flag and the output devices
 *   fwd-on | fwd-off      set the Samsung call_forwarding HAL flag (always run fwd-off after)
 *   tel-media | tel-voip  play 1 kHz beeps routed to TYPE_TELEPHONY (in-call music path)
 *   speaker | media       play beeps on the normal output (acoustic path, or forwarded path)
 *   rec-downlink | rec-uplink | rec-call | rec-mic
 *                         record 10 s to /data/local/tmp/<mode>.wav
 */
public final class Probe {
    private static final int RATE = 16000;

    /** Context that names the shell package, so audio policy attributes recording to it. */
    static final class ShellContext extends ContextWrapper {
        ShellContext() { super(null); }
        @Override public String getPackageName() { return "com.android.shell"; }
        @Override public String getOpPackageName() { return "com.android.shell"; }
        @Override public AttributionSource getAttributionSource() {
            return new AttributionSource.Builder(Process.SHELL_UID).setPackageName("com.android.shell").build();
        }
        @Override public Context getApplicationContext() { return this; }
    }

    /**
     * Gives app_process the minimum app state the audio stack expects (as scrcpy does):
     * a current ActivityThread with the shell package's ApplicationInfo and an Application.
     */
    private static void fakeAppState() {
        try {
            Class<?> at = Class.forName("android.app.ActivityThread");
            Constructor<?> c = at.getDeclaredConstructor();
            c.setAccessible(true);
            Object thread = c.newInstance();
            Field current = at.getDeclaredField("sCurrentActivityThread");
            current.setAccessible(true);
            current.set(null, thread);
            Field system = at.getDeclaredField("mSystemThread");
            system.setAccessible(true);
            system.setBoolean(thread, true);

            Class<?> bindClass = Class.forName("android.app.ActivityThread$AppBindData");
            Constructor<?> bc = bindClass.getDeclaredConstructor();
            bc.setAccessible(true);
            Object bind = bc.newInstance();
            ApplicationInfo info = new ApplicationInfo();
            info.packageName = "com.android.shell";
            Field appInfo = bindClass.getDeclaredField("appInfo");
            appInfo.setAccessible(true);
            appInfo.set(bind, info);
            Field bound = at.getDeclaredField("mBoundApplication");
            bound.setAccessible(true);
            bound.set(thread, bind);

            Application app = new Application();
            Method attach = ContextWrapper.class.getDeclaredMethod("attachBaseContext", Context.class);
            attach.setAccessible(true);
            attach.invoke(app, new ShellContext());
            Field initial = at.getDeclaredField("mInitialApplication");
            initial.setAccessible(true);
            initial.set(thread, app);
        } catch (Throwable t) {
            System.out.println("fakeAppState failed: " + t);
        }
    }

    public static void main(String[] args) throws Exception {
        Looper.prepareMainLooper();
        String mode = args.length > 0 ? args[0] : "query";
        // Recording needs the shell attribution; playback breaks with the fake app state.
        if (mode.startsWith("rec-")) fakeAppState();
        switch (mode) {
            case "query": query(); break;
            case "codecs": codecs(); break;
            case "fwd-on": setParam("call_forwarding=true"); query(); break;
            case "fwd-off": setParam("call_forwarding=false"); query(); break;
            case "tel-media": play(AudioAttributes.USAGE_MEDIA, true); break;
            case "tel-voip": play(AudioAttributes.USAGE_VOICE_COMMUNICATION, true); break;
            case "speaker": play(AudioAttributes.USAGE_VOICE_COMMUNICATION, false); break;
            case "media": play(AudioAttributes.USAGE_MEDIA, false); break;
            case "rec-downlink": record(MediaRecorder.AudioSource.VOICE_DOWNLINK, mode); break;
            case "rec-uplink": record(MediaRecorder.AudioSource.VOICE_UPLINK, mode); break;
            case "rec-call": record(MediaRecorder.AudioSource.VOICE_CALL, mode); break;
            case "rec-mic": record(MediaRecorder.AudioSource.MIC, mode); break;
            default: System.out.println("unknown mode " + mode);
        }
        // Binder threads keep app_process alive after main returns.
        System.exit(0);
    }

    /** Lists Opus encoders and decoders with their supported sample rates. */
    private static void codecs() {
        for (android.media.MediaCodecInfo info : new android.media.MediaCodecList(android.media.MediaCodecList.ALL_CODECS).getCodecInfos()) {
            for (String type : info.getSupportedTypes()) {
                if (!type.equalsIgnoreCase("audio/opus")) continue;
                android.media.MediaCodecInfo.AudioCapabilities a = info.getCapabilitiesForType(type).getAudioCapabilities();
                StringBuilder rates = new StringBuilder();
                if (a != null && a.getSupportedSampleRates() != null) for (int r : a.getSupportedSampleRates()) rates.append(r).append(' ');
                System.out.println((info.isEncoder() ? "encoder " : "decoder ") + info.getName()
                        + " rates=" + rates + " bitrate=" + (a == null ? "?" : a.getBitrateRange()));
            }
        }
    }

    private static void query() throws Exception {
        System.out.println("listing outputs...");
        for (AudioDeviceInfo d : outputs()) {
            System.out.println("output type=" + d.getType() + " name=" + d.getProductName() + " id=" + d.getId());
        }
        System.out.println("reading call_forwarding...");
        System.out.println("call_forwarding -> '" + getParam("call_forwarding") + "'");
    }

    private static void play(int usage, boolean telephony) throws Exception {
        AudioAttributes attrs = new AudioAttributes.Builder()
                .setUsage(usage)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build();
        AudioFormat format = new AudioFormat.Builder()
                .setSampleRate(RATE)
                .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .build();
        AudioTrack track = new AudioTrack.Builder()
                .setAudioAttributes(attrs)
                .setAudioFormat(format)
                .setTransferMode(AudioTrack.MODE_STREAM)
                .setBufferSizeInBytes(RATE * 2)
                .build();
        if (telephony) {
            AudioDeviceInfo tel = null;
            for (AudioDeviceInfo d : outputs()) if (d.getType() == AudioDeviceInfo.TYPE_TELEPHONY) tel = d;
            if (tel == null) {
                System.out.println("no TYPE_TELEPHONY output: the in-call music path is unavailable");
                return;
            }
            System.out.println("setPreferredDevice(TYPE_TELEPHONY) -> " + track.setPreferredDevice(tel));
        }
        short[] buf = new short[RATE / 10];
        track.play();
        System.out.println("playing beeps for 8 s, routed to " + (track.getRoutedDevice() == null ? "?" : track.getRoutedDevice().getType()));
        for (int i = 0; i < 80; i++) {
            boolean on = (i / 5) % 2 == 0;
            for (int n = 0; n < buf.length; n++) {
                buf[n] = on ? (short) (Math.sin(2 * Math.PI * 1000 * (i * buf.length + n) / RATE) * 12000) : 0;
            }
            track.write(buf, 0, buf.length);
        }
        track.stop();
        track.release();
        System.out.println("done");
    }

    private static void record(int source, String name) throws Exception {
        int min = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT);
        AudioRecord rec = new AudioRecord.Builder()
                .setContext(new ShellContext())
                .setAudioSource(source)
                .setAudioFormat(new AudioFormat.Builder()
                        .setSampleRate(RATE)
                        .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .build())
                .setBufferSizeInBytes(Math.max(min, RATE))
                .build();
        if (rec.getState() != AudioRecord.STATE_INITIALIZED) {
            System.out.println("AudioRecord failed to initialize for source " + source);
            return;
        }
        String path = "/data/local/tmp/" + name + ".wav";
        FileOutputStream out = new FileOutputStream(path);
        out.write(new byte[44]);
        byte[] buf = new byte[RATE / 5];
        long total = 0;
        double peak = 0;
        rec.startRecording();
        long end = System.currentTimeMillis() + 10_000;
        while (System.currentTimeMillis() < end) {
            int n = rec.read(buf, 0, buf.length);
            if (n <= 0) continue;
            for (int i = 0; i + 1 < n; i += 2) {
                int s = (short) ((buf[i] & 0xff) | (buf[i + 1] << 8));
                peak = Math.max(peak, Math.abs(s));
            }
            out.write(buf, 0, n);
            total += n;
        }
        rec.stop();
        rec.release();
        out.close();
        writeWavHeader(path, total);
        System.out.println("recorded " + total + " bytes to " + path + ", peak=" + (int) peak + (peak < 50 ? " (silence)" : ""));
    }

    private static AudioDeviceInfo[] outputs() throws Exception {
        Method m = AudioManager.class.getDeclaredMethod("getDevicesStatic", int.class);
        m.setAccessible(true);
        return (AudioDeviceInfo[]) m.invoke(null, AudioManager.GET_DEVICES_OUTPUTS);
    }

    private static void setParam(String kv) throws Exception {
        Class<?> c = Class.forName("android.media.AudioSystem");
        Object r = c.getMethod("setParameters", String.class).invoke(null, kv);
        System.out.println("setParameters(" + kv + ") -> " + r);
    }

    private static String getParam(String key) throws Exception {
        Class<?> c = Class.forName("android.media.AudioSystem");
        return (String) c.getMethod("getParameters", String.class).invoke(null, key);
    }

    private static void writeWavHeader(String path, long dataLen) throws Exception {
        RandomAccessFile f = new RandomAccessFile(path, "rw");
        f.seek(0);
        f.writeBytes("RIFF");
        f.writeInt(Integer.reverseBytes((int) (36 + dataLen)));
        f.writeBytes("WAVEfmt ");
        f.writeInt(Integer.reverseBytes(16));
        f.writeShort(Short.reverseBytes((short) 1));
        f.writeShort(Short.reverseBytes((short) 1));
        f.writeInt(Integer.reverseBytes(RATE));
        f.writeInt(Integer.reverseBytes(RATE * 2));
        f.writeShort(Short.reverseBytes((short) 2));
        f.writeShort(Short.reverseBytes((short) 16));
        f.writeBytes("data");
        f.writeInt(Integer.reverseBytes((int) dataLen));
        f.close();
    }
}
