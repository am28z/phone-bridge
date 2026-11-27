# The call-audio helper is started by name with app_process as the shell user.
-keep class io.github.am28z.phonebridge.bridge.audio.AudioHelper { public static void main(java.lang.String[]); }
-keep class io.github.am28z.phonebridge.bridge.audio.ShellAppState { *; }
